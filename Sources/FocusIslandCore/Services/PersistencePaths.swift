import Foundation

/// Where the app keeps its data: `~/Library/Application Support/FocusIsland/` by default, or the
/// directory named by `FOCUSISLAND_DATA_DIR`. Paths are resolved at run
/// time for the current user; nothing user-specific is hard-coded.
public struct PersistencePaths: Sendable {
    public let baseDirectory: URL

    public init(baseDirectory: URL? = nil) {
        let env = ProcessInfo.processInfo.environment
        if let baseDirectory {
            self.baseDirectory = baseDirectory
        } else if let override = env["FOCUSISLAND_DATA_DIR"], !override.isEmpty {
            // Lets a test launch use throwaway settings without touching the real ones.
            self.baseDirectory = URL(fileURLWithPath: override, isDirectory: true)
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
            self.baseDirectory = appSupport.appendingPathComponent("FocusIsland", isDirectory: true)
        }
    }

    public var timerStateURL: URL { baseDirectory.appendingPathComponent("timer_state.json") }
    public var themeConfigURL: URL { baseDirectory.appendingPathComponent("theme_config.json") }
    public var surfaceSettingsURL: URL { baseDirectory.appendingPathComponent("surface_settings.json") }
    public var hudStateURL: URL { baseDirectory.appendingPathComponent("hud_state.json") }
    /// Token Ledger: the user's own model rates and subscription fees.
    public var tokenLedgerSettingsURL: URL { baseDirectory.appendingPathComponent("token_ledger.json") }
    /// Token Ledger: per-log-file token counts, so a relaunch re-reads only changed logs.
    public var tokenLedgerCacheURL: URL { baseDirectory.appendingPathComponent("token_ledger_cache.json") }
}
