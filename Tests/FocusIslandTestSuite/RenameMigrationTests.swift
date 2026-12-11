import Foundation
import TokenisleCore

/// FocusIsland → Tokenisle (1.1.0): copy-only, idempotent migration of the data folder, the
/// UserDefaults domain and the Grok Bot keychain item, plus new-before-old environment variables.
extension TokenisleTestRunner {
    static func runRenameMigrationTests(_ harness: TestHarness) {
        func check(_ condition: Bool, _ name: String, file: String = #file, line: Int = #line) {
            harness.check(condition, name, file: file, line: line)
        }
        let fm = FileManager.default

        // 1. Data directory: copied when only the old one exists; the old one is kept.
        do {
            let root = fm.temporaryDirectory.appendingPathComponent("TokenisleRename-\(UUID().uuidString)", isDirectory: true)
            let old = root.appendingPathComponent("FocusIsland", isDirectory: true)
            let new = root.appendingPathComponent("Tokenisle", isDirectory: true)
            try? fm.createDirectory(at: old.appendingPathComponent("sub"), withIntermediateDirectories: true)
            try? Data("timer".utf8).write(to: old.appendingPathComponent("timer_state.json"))
            try? Data("nested".utf8).write(to: old.appendingPathComponent("sub/x.json"))

            let first = RenameMigration.migrateDataDirectory(from: old, to: new)
            check(first == .copied, "rename: data folder copied when only the old one exists")
            check((try? String(contentsOf: new.appendingPathComponent("timer_state.json"), encoding: .utf8)) == "timer", "rename: copied file content")
            check((try? String(contentsOf: new.appendingPathComponent("sub/x.json"), encoding: .utf8)) == "nested", "rename: nested files copied")
            check(fm.fileExists(atPath: old.appendingPathComponent("timer_state.json").path), "rename: old data folder is not deleted")
            let leftovers = ((try? fm.contentsOfDirectory(atPath: root.path)) ?? []).filter { $0.contains("migrating") }
            check(leftovers.isEmpty, "rename: no staging folder left behind")

            // 2. New folder exists: nothing is overwritten (idempotent).
            try? Data("changed in new".utf8).write(to: new.appendingPathComponent("timer_state.json"))
            try? Data("changed in old".utf8).write(to: old.appendingPathComponent("timer_state.json"))
            let second = RenameMigration.migrateDataDirectory(from: old, to: new)
            check(second == .newAlreadyExists, "rename: second run does nothing")
            check((try? String(contentsOf: new.appendingPathComponent("timer_state.json"), encoding: .utf8)) == "changed in new", "rename: existing new folder not overwritten")
            check((try? String(contentsOf: old.appendingPathComponent("timer_state.json"), encoding: .utf8)) == "changed in old", "rename: old folder untouched on second run")

            // 3. No old folder: nothing happens, no new folder is created.
            let none = root.appendingPathComponent("Nothing", isDirectory: true)
            let fresh = root.appendingPathComponent("Fresh", isDirectory: true)
            check(RenameMigration.migrateDataDirectory(from: none, to: fresh) == .noLegacyDirectory, "rename: no old folder → nothing to do")
            check(!fm.fileExists(atPath: fresh.path), "rename: no new folder created without an old one")
            try? fm.removeItem(at: root)
        }

        // 4. Environment variables: new name first, old name as a fallback, empty counts as unset.
        do {
            let names = AppIdentity.dataDirectoryEnvironmentNames
            check(names == ["TOKENISLE_DATA_DIR", "FOCUSISLAND_DATA_DIR"], "rename: data dir env names, new first")
            check(AppIdentity.firstEnvironmentValue(names, in: ["TOKENISLE_DATA_DIR": "/new", "FOCUSISLAND_DATA_DIR": "/old"]) == "/new", "rename: new env var wins")
            check(AppIdentity.firstEnvironmentValue(names, in: ["FOCUSISLAND_DATA_DIR": "/old"]) == "/old", "rename: old env var still read")
            check(AppIdentity.firstEnvironmentValue(names, in: ["TOKENISLE_DATA_DIR": "  ", "FOCUSISLAND_DATA_DIR": "/old"]) == "/old", "rename: empty new env var falls back")
            check(AppIdentity.firstEnvironmentValue(names, in: [:]) == nil, "rename: no env var → nil")
            let viaOld = PersistencePaths(environment: ["FOCUSISLAND_DATA_DIR": "/tmp/fi-old"])
            check(viaOld.baseDirectory.path == "/tmp/fi-old", "rename: PersistencePaths honours the old env var")
            let viaNew = PersistencePaths(environment: ["TOKENISLE_DATA_DIR": "/tmp/ti-new", "FOCUSISLAND_DATA_DIR": "/tmp/fi-old"])
            check(viaNew.baseDirectory.path == "/tmp/ti-new", "rename: PersistencePaths prefers the new env var")
            let byDefault = PersistencePaths(environment: [:])
            check(byDefault.baseDirectory.lastPathComponent == "Tokenisle", "rename: default data folder is Tokenisle")
            check(ClaudeStatusLineBridge.legacyDefaultURL(environment: ["TOKENISLE_DATA_DIR": "/x"]) == nil, "rename: no legacy bridge file with an override")
            check(ClaudeStatusLineBridge.legacyDefaultURL(environment: [:])?.deletingLastPathComponent().lastPathComponent == "FocusIsland", "rename: legacy bridge file is in the FocusIsland folder")
        }

        // 5. UserDefaults: copied once, keys renamed, never over existing settings.
        do {
            let legacy: [String: Any] = ["FocusIsland.claudeWebBackup": true, "otherKey": 3, "NSWindow Frame x": "1 2 3 4"]
            let plan = RenameMigration.defaultsToCopy(legacy: legacy, current: nil)
            check(plan?["Tokenisle.claudeWebBackup"] as? Bool == true, "rename: FocusIsland.* keys become Tokenisle.*")
            check(plan?["otherKey"] as? Int == 3, "rename: other keys keep their names")
            check(plan?["NSWindow Frame x"] == nil, "rename: AppKit keys are not copied")
            check(RenameMigration.defaultsToCopy(legacy: legacy, current: ["Tokenisle.claudeWebBackup": false]) == nil, "rename: new domain with own keys → nothing copied")
            check(RenameMigration.defaultsToCopy(legacy: legacy, current: [RenameMigration.defaultsMigratedKey: true]) == nil, "rename: marker set → nothing copied")
            check(RenameMigration.defaultsToCopy(legacy: [:], current: nil) == nil, "rename: empty old domain → nothing copied")

            let suite = "Tokenisle.selftest.rename.\(UUID().uuidString)"
            if let target = UserDefaults(suiteName: suite) {
                let copied = RenameMigration.migrateDefaults(legacyDomain: legacy, into: target, targetDomainName: suite)
                check(copied == 2, "rename: two settings copied")
                check(target.bool(forKey: "Tokenisle.claudeWebBackup"), "rename: copied value readable")
                check(target.bool(forKey: RenameMigration.defaultsMigratedKey), "rename: marker written")
                target.set(false, forKey: "Tokenisle.claudeWebBackup")
                let again = RenameMigration.migrateDefaults(legacyDomain: legacy, into: target, targetDomainName: suite)
                check(again == 0 && !target.bool(forKey: "Tokenisle.claudeWebBackup"), "rename: defaults copied only once")
                check(legacy.count == 3, "rename: old domain unchanged")
                target.removePersistentDomain(forName: suite)
            } else {
                check(false, "rename: could not create a throwaway defaults suite")
            }
        }

        // 6. Keychain: decision logic and copy-not-move, with an in-memory store.
        do {
            check(RenameMigration.keychainDecision(currentExists: true, legacyAlreadyTried: false, legacyServicesWithItem: ["old"]) == .useCurrent, "rename: keychain uses the new item first")
            check(RenameMigration.keychainDecision(currentExists: false, legacyAlreadyTried: false, legacyServicesWithItem: ["old"]) == .copyFromLegacy("old"), "rename: keychain copies from the old service")
            check(RenameMigration.keychainDecision(currentExists: false, legacyAlreadyTried: true, legacyServicesWithItem: ["old"]) == .none, "rename: keychain does not revive after sign-out")
            check(RenameMigration.keychainDecision(currentExists: false, legacyAlreadyTried: false, legacyServicesWithItem: []) == .none, "rename: keychain nothing to copy")

            var store: [String: Data] = ["old.grokbot|acct": Data("tok".utf8)]
            var tried = false
            func run() -> Data? {
                RenameMigration.loadMigratingKeychainItem(
                    service: "new.grokbot", legacyServices: ["old.grokbot"], account: "acct",
                    legacyAlreadyTried: tried, markTried: { tried = true },
                    load: { store["\($0)|\($1)"] },
                    save: { store["\($0)|\($1)"] = $2; return true })
            }
            check(run() == Data("tok".utf8), "rename: keychain item read through the old service")
            check(store["new.grokbot|acct"] == Data("tok".utf8), "rename: keychain item copied to the new service")
            check(store["old.grokbot|acct"] == Data("tok".utf8), "rename: old keychain item kept")
            check(tried, "rename: keychain migration marked as tried")
            store["new.grokbot|acct"] = nil // sign out
            check(run() == nil, "rename: signing out is not undone by the old item")
        }
    }
}
