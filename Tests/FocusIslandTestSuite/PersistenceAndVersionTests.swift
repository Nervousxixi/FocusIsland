import Foundation
import FocusIslandCore

/// `VERSION` as the single source of truth (checked against `build_app.sh`), and the JSON files:
/// corrupt-file backups, field-by-field lenient decoding, and `FOCUSISLAND_DATA_DIR`.
extension FocusIslandTestRunner {
    static func runPersistenceAndVersionTests(_ harness: TestHarness) {
        func check(_ condition: Bool, _ name: String, file: String = #file, line: Int = #line) {
            harness.check(condition, name, file: file, line: line)
        }

        // 12. Version: one source of truth (VERSION file)
        do {
            let root = URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            let fileVersion = (try? String(contentsOf: root.appendingPathComponent("VERSION"), encoding: .utf8))
                .flatMap(AppVersion.parseVersionFile)
            check(fileVersion != nil && AppVersion.isWellFormed(fileVersion ?? ""), "VERSION file holds an X.Y.Z version")
            check(fileVersion == AppVersion.fallback, "AppVersion.fallback matches the VERSION file")
            check(AppVersion.resolve(infoDictionary: ["CFBundleShortVersionString": "9.8.7"]) == "9.8.7", "bundle version wins when present")
            check(AppVersion.resolve(infoDictionary: nil) == AppVersion.fallback
                  && AppVersion.resolve(infoDictionary: ["CFBundleShortVersionString": "  "]) == AppVersion.fallback, "no bundle version falls back")
            check(AppVersion.parseVersionFile("\n  1.2.1  \nignored\n") == "1.2.1", "VERSION parsing skips blank lines and spaces")
            check(!AppVersion.isWellFormed("1.2") && !AppVersion.isWellFormed("1.2.x") && AppVersion.isWellFormed("10.0.12"), "version format check")
            let script = (try? String(contentsOf: root.appendingPathComponent("scripts/build_app.sh"), encoding: .utf8)) ?? ""
            check(script.contains("<string>${APP_VERSION}</string>") && script.contains("VERSION"), "build_app.sh writes the plist version from VERSION")
            let hardcoded = script.range(of: #"CFBundleShortVersionString</key>\s*<string>[0-9]"#, options: .regularExpression)
            check(hardcoded == nil, "build_app.sh has no hard-coded version")
        }

        // 13. Persistence: never lose the user's data to a bad file
        do {
            func tempDir() -> URL {
                let dir = FileManager.default.temporaryDirectory.appendingPathComponent("FocusIslandTest-\(UUID().uuidString)")
                try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                return dir
            }
            func files(in dir: URL) -> [String] {
                ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).sorted()
            }

            // Unreadable JSON: moved aside byte for byte, defaults used, later saves leave the backup alone.
            do {
                let dir = tempDir()
                defer { try? FileManager.default.removeItem(at: dir) }
                let paths = PersistencePaths(baseDirectory: dir)
                let garbage = Data("{\"sessions\": [ {\"durationSeconds\": 1500, ".utf8)
                try? garbage.write(to: paths.timerStateURL)
                let store = TimerStore(paths: paths, enableSystemAlerts: false)
                check(store.sessions.isEmpty && store.mode == .pomodoro, "corrupt timer state falls back to defaults")
                let backup = store.loadBackupURL
                check(backup != nil && backup?.lastPathComponent.hasPrefix("timer_state.json.corrupt-") == true, "corrupt timer state is renamed to .corrupt-<time>")
                check(backup.flatMap { try? Data(contentsOf: $0) } == garbage, "the backup keeps the original bytes")
                check(!FileManager.default.fileExists(atPath: paths.timerStateURL.path), "the corrupt file is moved, not copied")
                store.addTag(name: "After", colorHex: "#EF4444")
                check(backup.flatMap { try? Data(contentsOf: $0) } == garbage, "a later save does not touch the backup")
                check(files(in: dir).count == 2, "only the new state file and the backup exist (atomic write leaves no temp file)")
            }

            // Older file without newer fields, and settings missing some keys.
            do {
                let dir = tempDir()
                defer { try? FileManager.default.removeItem(at: dir) }
                let paths = PersistencePaths(baseDirectory: dir)
                let legacy = #"{"settings":{"focusMinutes":50},"sessions":[{"id":"6F1B3C1E-0000-4000-8000-000000000001","tagName":"Math","mode":"pomodoro","durationSeconds":1500,"endedAt":786000000}]}"#
                try? Data(legacy.utf8).write(to: paths.timerStateURL)
                let store = TimerStore(paths: paths, enableSystemAlerts: false)
                check(store.sessions.count == 1 && store.sessions.first?.durationSeconds == 1500, "older timer file keeps its history")
                check(store.settings.focusMinutes == 50 && store.settings.shortBreakMinutes == 5 && store.settings.soundEnabled, "missing settings fields take their defaults")
                check(store.mode == .pomodoro && store.phase == .focus && !store.tags.isEmpty, "missing mode / phase / tags take defaults")
                check(store.loadBackupURL == nil, "a clean older file needs no backup")
            }

            // Hand-edited out-of-range durations are clamped when loaded from disk.
            do {
                let dir = tempDir()
                defer { try? FileManager.default.removeItem(at: dir) }
                let paths = PersistencePaths(baseDirectory: dir)
                let outOfRange = #"{"settings":{"focusMinutes":999,"shortBreakMinutes":0,"longBreakMinutes":-5,"stopwatchCycleMinutes":500}}"#
                try? Data(outOfRange.utf8).write(to: paths.timerStateURL)
                let store = TimerStore(paths: paths, enableSystemAlerts: false)
                check(
                    store.settings.focusMinutes == 300
                        && store.settings.shortBreakMinutes == 1
                        && store.settings.longBreakMinutes == 1
                        && store.settings.stopwatchCycleMinutes == 240,
                    "loadState clamps hand-edited out-of-range timer durations"
                )
            }

            // One unreadable session among good ones: the rest load, a copy of the file is kept.
            do {
                let dir = tempDir()
                defer { try? FileManager.default.removeItem(at: dir) }
                let paths = PersistencePaths(baseDirectory: dir)
                let mixed = #"{"mode":"stopwatch","phase":"focus","sessions":[{"tagName":"A","mode":"pomodoro","durationSeconds":600,"endedAt":786000000},{"tagName":"broken","mode":"pomodoro"},{"tagName":"B","mode":"fromTheFuture","durationSeconds":300,"endedAt":786000100},42]}"#
                try? Data(mixed.utf8).write(to: paths.timerStateURL)
                let store = TimerStore(paths: paths, enableSystemAlerts: false)
                check(store.sessions.map(\.tagName) == ["A", "B"], "unreadable entries are skipped, the rest of the history loads")
                check(store.sessions.last?.mode == .pomodoro, "an unknown session mode falls back instead of dropping the session")
                check(store.mode == .stopwatch, "other fields still load next to a bad entry")
                let copy = store.loadBackupURL
                check(copy.flatMap { try? Data(contentsOf: $0) } == Data(mixed.utf8), "a file with skipped entries is copied aside before it is rewritten")
                check(FileManager.default.fileExists(atPath: paths.timerStateURL.path), "a partly readable file stays in place")
            }

            // History of the wrong type: not silently replaced by an empty list.
            do {
                let dir = tempDir()
                defer { try? FileManager.default.removeItem(at: dir) }
                let paths = PersistencePaths(baseDirectory: dir)
                try? Data(#"{"sessions":"oops"}"#.utf8).write(to: paths.timerStateURL)
                let store = TimerStore(paths: paths, enableSystemAlerts: false)
                check(store.sessions.isEmpty && store.loadBackupURL != nil, "a history of the wrong type is kept in a backup")
            }

            // Theme and surface settings.
            do {
                let dir = tempDir()
                defer { try? FileManager.default.removeItem(at: dir) }
                let paths = PersistencePaths(baseDirectory: dir)
                try? Data("not json".utf8).write(to: paths.themeConfigURL)
                try? Data(#"{"hasCompletedOnboarding":true,"language":"fr","islandSlotOverride":"sideways","showMenuBar":"yes","platformOrder":["gemini","nope","claude"],"usageRefreshIntervalSeconds":300}"#.utf8).write(to: paths.surfaceSettingsURL)
                let manager = ThemeManager(paths: paths)
                check(manager.theme == ThemeConfig(), "corrupt theme falls back to the default theme")
                check(files(in: dir).contains(where: { $0.hasPrefix("theme_config.json.corrupt-") }), "corrupt theme file is renamed, not lost")
                let s = manager.surfaces
                check(s.hasCompletedOnboarding && s.usageRefreshIntervalSeconds == 300, "good settings survive next to bad ones")
                check(s.language == .system && s.islandSlotOverride == .automatic && s.showMenuBar, "unknown enum values and wrong types fall back per field")
                check(s.platformOrder == [.gemini, .claude], "an unknown platform is dropped from the saved order")
            }

            // Backup names never collide.
            do {
                let dir = tempDir()
                defer { try? FileManager.default.removeItem(at: dir) }
                let url = dir.appendingPathComponent("x.json")
                let when = Date(timeIntervalSince1970: 1_800_000_000)
                try? Data("1".utf8).write(to: url)
                let first = JSONFileStore.backUpCorruptFile(at: url, now: when)
                try? Data("2".utf8).write(to: url)
                let second = JSONFileStore.backUpCorruptFile(at: url, now: when)
                check(first != nil && second != nil && first != second, "two backups in the same second get distinct names")
                check(first.flatMap { try? String(contentsOf: $0, encoding: .utf8) } == "1", "the earlier backup is not overwritten")
                check(JSONFileStore.load(Int.self, from: dir.appendingPathComponent("missing.json")).value == nil, "a missing file loads as missing")
                if case .missing = JSONFileStore.load(Int.self, from: dir.appendingPathComponent("missing.json")) {
                    check(true, "missing file is not treated as corrupt")
                } else {
                    check(false, "missing file is not treated as corrupt")
                }
            }

            // FOCUSISLAND_DATA_DIR redirects every data file.
            do {
                let dir = tempDir()
                defer { try? FileManager.default.removeItem(at: dir) }
                let previous = ProcessInfo.processInfo.environment["FOCUSISLAND_DATA_DIR"]
                setenv("FOCUSISLAND_DATA_DIR", dir.path, 1)
                let paths = PersistencePaths()
                check(paths.timerStateURL.deletingLastPathComponent().standardizedFileURL.path == dir.standardizedFileURL.path, "FOCUSISLAND_DATA_DIR redirects the data directory")
                if let previous { setenv("FOCUSISLAND_DATA_DIR", previous, 1) } else { unsetenv("FOCUSISLAND_DATA_DIR") }
            }
        }

        // hud_state.json: the screen-edge panel's saved position (PersistedHUDState)
        do {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("FocusIslandTest-\(UUID().uuidString)")
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: dir) }
            let url = dir.appendingPathComponent("hud_state.json")

            check(PersistedHUDState.load(from: url) == nil, "missing hud_state.json loads as nil")

            let state = PersistedHUDState(edge: .right, anchorRatio: 0.4, freeOrigin: CGPoint(x: 120, y: 340), isPinned: true, dockScreenID: "ABC-123")
            check(state.freeOriginX == 120 && state.freeOriginY == 340, "live origin is split into x / y")
            check(state.save(to: url), "hud state saves")
            check(PersistedHUDState.load(from: url) == state, "hud state round-trips through the file")

            let noOrigin = PersistedHUDState(edge: .none, anchorRatio: 0.5, freeOrigin: nil, isPinned: false, dockScreenID: nil)
            check(noOrigin.freeOriginX == nil && noOrigin.freeOriginY == nil && noOrigin.restoredFreeOrigin == nil, "no live origin saves no origin")

            // Same JSON keys as the old in-app struct, so existing files keep loading.
            let encoded = (try? JSONEncoder().encode(state)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
            check(Set(encoded.keys) == ["edge", "anchorRatio", "freeOriginX", "freeOriginY", "isPinned", "dockScreenID"], "hud_state.json keys unchanged")
            check(encoded["edge"] as? String == "right", "dock edge is stored by raw value")

            // Files from 1.2.1 and earlier have no dockScreenID.
            let legacy = #"{"edge":"left","anchorRatio":0.25,"isPinned":false}"#
            try? Data(legacy.utf8).write(to: url)
            let old = PersistedHUDState.load(from: url)
            check(old?.edge == .left && old?.anchorRatio == 0.25 && old?.dockScreenID == nil && old?.restoredFreeOrigin == nil, "1.2.1 hud_state.json still loads")

            // Restored values are sanitized exactly as before.
            func with(ratio: CGFloat, x: CGFloat?, y: CGFloat?) -> PersistedHUDState {
                PersistedHUDState(edge: .left, anchorRatio: ratio, freeOriginX: x, freeOriginY: y, isPinned: false, dockScreenID: nil)
            }
            check(with(ratio: 1.7, x: nil, y: nil).restoredAnchorRatio == 1, "anchor ratio above 1 clamps to 1")
            check(with(ratio: -0.3, x: nil, y: nil).restoredAnchorRatio == 0, "anchor ratio below 0 clamps to 0")
            check(with(ratio: .nan, x: nil, y: nil).restoredAnchorRatio == 0, "NaN anchor ratio restores as 0")
            check(with(ratio: 0.6, x: nil, y: nil).restoredAnchorRatio == 0.6, "valid anchor ratio is kept")
            check(with(ratio: 0, x: 10, y: 20).restoredFreeOrigin == CGPoint(x: 10, y: 20), "finite origin is restored")
            check(with(ratio: 0, x: 10, y: nil).restoredFreeOrigin == nil, "half an origin is not restored")
            check(with(ratio: 0, x: .infinity, y: 20).restoredFreeOrigin == nil, "infinite origin is not restored")
            check(with(ratio: 0, x: 10, y: .nan).restoredFreeOrigin == nil, "NaN origin is not restored")

            // An unreadable file is moved aside and the panel falls back to defaults.
            try? Data("{not json".utf8).write(to: url)
            check(PersistedHUDState.load(from: url) == nil, "corrupt hud_state.json loads as nil")
            let leftovers = ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? [])
            check(!leftovers.contains("hud_state.json") && leftovers.contains { $0.hasPrefix("hud_state.json.corrupt-") }, "corrupt hud_state.json is backed up, not deleted")
        }
    }
}
