import Foundation

/// The app's names, current and before the rename to Tokenisle (1.1.0).
///
/// The legacy values are kept on purpose: they are only read, to carry an existing user's data,
/// settings and Grok Bot sign-in over to the new names. Nothing under a legacy name is ever deleted.
public enum AppIdentity {
    public static let name = "Tokenisle"
    public static let bundleIdentifier = "io.github.nervousxixi.Tokenisle"
    public static let dataDirectoryName = "Tokenisle"

    /// Data-directory override; the first non-empty one wins (new name first).
    public static let dataDirectoryEnvironmentNames = ["TOKENISLE_DATA_DIR", "FOCUSISLAND_DATA_DIR"]

    // Names before the rename (FocusIsland 1.0.x). Read-only fallbacks.
    public static let legacyName = "FocusIsland"
    public static let legacyBundleIdentifier = "io.github.nervousxixi.FocusIsland"
    public static let legacyDataDirectoryName = "FocusIsland"
    public static let legacyDefaultsKeyPrefix = "FocusIsland."
    public static let defaultsKeyPrefix = "Tokenisle."

    /// The first variable in `names` that is set to a non-empty value (after trimming spaces).
    public static func firstEnvironmentValue(_ names: [String], in environment: [String: String]) -> String? {
        for name in names {
            if let value = environment[name]?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty {
                return value
            }
        }
        return nil
    }
}

/// One-time, copy-only migration from FocusIsland to Tokenisle. Every step is idempotent and
/// never removes or overwrites anything that already exists under the old or the new name.
public enum RenameMigration {
    // MARK: - Data directory

    public enum DirectoryOutcome: Equatable, Sendable {
        /// The old directory was copied to the new location.
        case copied
        /// The new directory already exists; nothing was done.
        case newAlreadyExists
        /// There is no old directory; nothing was done.
        case noLegacyDirectory
        case failed(String)
    }

    /// Copies `legacy` (the whole directory) to `current` when `current` does not exist yet and
    /// `legacy` does. The copy goes to a temporary sibling first and is then renamed into place,
    /// so a failed copy never leaves a half-filled `current` behind. `legacy` is left untouched.
    @discardableResult
    public static func migrateDataDirectory(from legacy: URL, to current: URL, fileManager: FileManager = .default) -> DirectoryOutcome {
        var isDir: ObjCBool = false
        if fileManager.fileExists(atPath: current.path) { return .newAlreadyExists }
        guard fileManager.fileExists(atPath: legacy.path, isDirectory: &isDir), isDir.boolValue else {
            return .noLegacyDirectory
        }
        let parent = current.deletingLastPathComponent()
        let staging = parent.appendingPathComponent(".\(current.lastPathComponent).migrating-\(UUID().uuidString)", isDirectory: true)
        do {
            try fileManager.createDirectory(at: parent, withIntermediateDirectories: true)
            try fileManager.copyItem(at: legacy, to: staging)
            try fileManager.moveItem(at: staging, to: current)
            return .copied
        } catch {
            // Only our own staging copy is cleaned up; `legacy` is never touched.
            try? fileManager.removeItem(at: staging)
            if fileManager.fileExists(atPath: current.path) { return .newAlreadyExists }
            return .failed(error.localizedDescription)
        }
    }

    // MARK: - UserDefaults

    /// Set in the new defaults domain once the old domain has been looked at.
    public static let defaultsMigratedKey = "Tokenisle.migratedFromFocusIsland"

    /// The values to write into the new domain, or nil when nothing should be copied: the marker
    /// is already set, the new domain already holds keys of this app, or the old domain is empty.
    /// Keys named `FocusIsland.*` are carried over as `Tokenisle.*` (the app's own keys were
    /// renamed with the app); all other keys keep their names.
    public static func defaultsToCopy(legacy: [String: Any]?, current: [String: Any]?) -> [String: Any]? {
        let current = current ?? [:]
        if current[defaultsMigratedKey] != nil { return nil }
        guard let legacy, !legacy.isEmpty else { return nil }
        let ownKeys = current.keys.filter { !isSystemKey($0) }
        if !ownKeys.isEmpty { return nil }
        var out: [String: Any] = [:]
        for (key, value) in legacy where !isSystemKey(key) {
            out[renamedDefaultsKey(key)] = value
        }
        return out
    }

    public static func renamedDefaultsKey(_ key: String) -> String {
        guard key.hasPrefix(AppIdentity.legacyDefaultsKeyPrefix) else { return key }
        return AppIdentity.defaultsKeyPrefix + key.dropFirst(AppIdentity.legacyDefaultsKeyPrefix.count)
    }

    /// Keys AppKit writes on its own (window frames, `NS*`, `Apple*`): not the app's settings.
    static func isSystemKey(_ key: String) -> Bool {
        key.hasPrefix("NS") || key.hasPrefix("Apple") || key.hasPrefix("com.apple.")
    }

    /// Copies the old domain's values into `target` once (see `defaultsToCopy`), then sets the
    /// marker so it never runs again. Returns how many values were copied. The old domain is not
    /// changed.
    @discardableResult
    public static func migrateDefaults(legacyDomain: [String: Any]?, into target: UserDefaults, targetDomainName: String) -> Int {
        let current = target.persistentDomain(forName: targetDomainName)
        if current?[defaultsMigratedKey] != nil { return 0 }
        guard let legacyDomain, !legacyDomain.isEmpty else { return 0 }
        let values = defaultsToCopy(legacy: legacyDomain, current: current) ?? [:]
        for (key, value) in values {
            target.set(value, forKey: key)
        }
        target.set(true, forKey: defaultsMigratedKey)
        return values.count
    }

    // MARK: - Keychain

    public enum KeychainDecision: Equatable, Sendable {
        /// Use the item under the new service name.
        case useCurrent
        /// Nothing under the new name: copy the item found under this old service name.
        case copyFromLegacy(String)
        /// Nothing to use.
        case none
    }

    /// Decides where a keychain item comes from. The old services are looked at only until the
    /// migration has been tried once (`legacyAlreadyTried`), so signing out (which deletes only the
    /// new item) does not bring the old sign-in back.
    public static func keychainDecision(currentExists: Bool, legacyAlreadyTried: Bool, legacyServicesWithItem: [String]) -> KeychainDecision {
        if currentExists { return .useCurrent }
        if legacyAlreadyTried { return .none }
        if let first = legacyServicesWithItem.first { return .copyFromLegacy(first) }
        return .none
    }

    /// Reads `service`/`account`; if absent and not tried before, reads the first old service that
    /// has the item and saves a copy under `service` (the old item is kept). `markTried` is called
    /// once the old services have been looked at.
    public static func loadMigratingKeychainItem(
        service: String,
        legacyServices: [String],
        account: String,
        legacyAlreadyTried: Bool,
        markTried: () -> Void,
        load: (String, String) -> Data?,
        save: (String, String, Data) -> Bool
    ) -> Data? {
        if let data = load(service, account) { return data }
        if legacyAlreadyTried { return nil }
        defer { markTried() }
        for legacy in legacyServices {
            if let data = load(legacy, account) {
                _ = save(service, account, data)
                return data
            }
        }
        return nil
    }

    // MARK: - At launch

    /// Runs the file and defaults steps for the real app. Skipped when a data-directory override
    /// is set (a test run) or when not running as the Tokenisle bundle (`swift run`, tests).
    public static func runAtLaunch(
        bundleIdentifier: String? = Bundle.main.bundleIdentifier,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) {
        guard bundleIdentifier == AppIdentity.bundleIdentifier else { return }
        if AppIdentity.firstEnvironmentValue(AppIdentity.dataDirectoryEnvironmentNames, in: environment) == nil {
            let appSupport = PersistencePaths.applicationSupportDirectory()
            migrateDataDirectory(
                from: appSupport.appendingPathComponent(AppIdentity.legacyDataDirectoryName, isDirectory: true),
                to: appSupport.appendingPathComponent(AppIdentity.dataDirectoryName, isDirectory: true)
            )
        }
        let legacy = UserDefaults.standard.persistentDomain(forName: AppIdentity.legacyBundleIdentifier)
        migrateDefaults(legacyDomain: legacy, into: .standard, targetDomainName: AppIdentity.bundleIdentifier)
    }
}
