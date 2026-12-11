import Foundation
import AppKit
import SwiftUI

/// Appearance (`theme_config.json`) and all user-facing switches (`surface_settings.json`):
/// which modules and desktop entry points are on, hotkeys, language, island preferences.
/// Every change is normalised (at least one module and one entry point stay on) and saved.
@MainActor
public final class ThemeManager: ObservableObject {
    @Published public var theme: ThemeConfig {
        didSet { saveTheme() }
    }
    @Published public var surfaces: SurfaceSettings {
        didSet {
            let repaired = surfaces.normalizedModules
            if repaired != surfaces {
                surfaces = repaired
                return
            }
            saveSurfaces()
        }
    }
    @Published public private(set) var systemIsDark: Bool

    private let paths: PersistencePaths
    private var appearanceObserver: NSObjectProtocol?

    /// Serial queue for the debounced JSON writes, so the file I/O stays off the main thread and
    /// writes to the same file never overlap or go out of order.
    private static let persistenceQueue = DispatchQueue(
        label: "io.github.nervousxixi.FocusIsland.persistence",
        qos: .utility
    )
    /// `0` writes synchronously on every change (unit tests); above `0` a burst of changes (a
    /// slider drag, a color picker) is written once, this long after the last one.
    private let saveDebounceSeconds: TimeInterval
    private var themeSaveWorkItem: DispatchWorkItem?
    private var surfacesSaveWorkItem: DispatchWorkItem?
    private var themeDirty = false
    private var surfacesDirty = false

    public init(paths: PersistencePaths = PersistencePaths(), saveDebounceSeconds: TimeInterval = 0) {
        self.paths = paths
        self.saveDebounceSeconds = max(0, saveDebounceSeconds)
        self.systemIsDark = Self.detectSystemDarkMode()
        self.theme = Self.loadTheme(from: paths) ?? ThemeConfig()
        self.surfaces = (Self.loadSurfaces(from: paths) ?? SurfaceSettings()).normalizedModules

        appearanceObserver = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("AppleInterfaceThemeChangedNotification"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.updateSystemIsDark(Self.detectSystemDarkMode())
            }
        }
    }

    deinit {
        if let appearanceObserver {
            DistributedNotificationCenter.default().removeObserver(appearanceObserver)
        }
    }

    /// The appearance notification is also posted for accent / highlight color changes and can
    /// arrive more than once per switch; only a real change is published, so the views observing
    /// the manager (every panel) do not re-render for nothing.
    public func updateSystemIsDark(_ isDark: Bool) {
        if systemIsDark != isDark { systemIsDark = isDark }
    }

    public var effectiveIsDark: Bool {
        switch theme.appearance {
        case .system: return systemIsDark
        case .light: return false
        case .dark: return true
        }
    }

    /// Reads `surfaces`, so every view observing the manager re-renders when the language changes.
    public var resolvedLanguage: ResolvedLanguage { surfaces.language.effectiveLanguage }
    public var isEnglish: Bool { resolvedLanguage == .english }

    public var preferredColorScheme: ColorScheme {
        effectiveIsDark ? .dark : .light
    }

    public var activePalette: PaletteConfig {
        effectiveIsDark ? theme.darkPalette : theme.lightPalette
    }

    public func updateActivePalette(_ transform: (inout PaletteConfig) -> Void) {
        if effectiveIsDark {
            var copy = theme.darkPalette
            transform(&copy)
            theme.darkPalette = copy
        } else {
            var copy = theme.lightPalette
            transform(&copy)
            theme.lightPalette = copy
        }
    }

    public func resetCurrentPaletteToDefault() {
        if effectiveIsDark {
            theme.darkPalette = .defaultDark
        } else {
            theme.lightPalette = .defaultLight
        }
    }

    public func resetAllPalettesToDefault() {
        theme.lightPalette = .defaultLight
        theme.darkPalette = .defaultDark
    }

    public static func detectSystemDarkMode() -> Bool {
        let style = UserDefaults.standard.string(forKey: "AppleInterfaceStyle")
        if let style, style.caseInsensitiveCompare("Dark") == .orderedSame {
            return true
        }
        if let app = NSApp {
            let match = app.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua])
            return match == .darkAqua
        }
        return false
    }

    private func saveTheme() {
        guard saveDebounceSeconds > 0 else {
            JSONFileStore.save(theme, to: paths.themeConfigURL)
            return
        }
        themeDirty = true
        themeSaveWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.themeSaveWorkItem = nil
            self.writeThemeIfDirty()
        }
        themeSaveWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + saveDebounceSeconds, execute: item)
    }

    private func saveSurfaces() {
        guard saveDebounceSeconds > 0 else {
            JSONFileStore.save(surfaces, to: paths.surfaceSettingsURL)
            return
        }
        surfacesDirty = true
        surfacesSaveWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.surfacesSaveWorkItem = nil
            self.writeSurfacesIfDirty()
        }
        surfacesSaveWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + saveDebounceSeconds, execute: item)
    }

    /// Hands the current value to the persistence queue; the value is copied here, on the main
    /// actor, so the background write never reads live state.
    private func writeThemeIfDirty() {
        guard themeDirty else { return }
        themeDirty = false
        let value = theme
        let url = paths.themeConfigURL
        Self.persistenceQueue.async {
            JSONFileStore.save(value, to: url)
        }
    }

    private func writeSurfacesIfDirty() {
        guard surfacesDirty else { return }
        surfacesDirty = false
        let value = surfaces
        let url = paths.surfaceSettingsURL
        Self.persistenceQueue.async {
            JSONFileStore.save(value, to: url)
        }
    }

    /// Writes anything a debounce is still holding back and waits until every queued write is on
    /// disk. Called when the app quits; does nothing when saves are synchronous.
    public func flushPendingSaves() {
        guard saveDebounceSeconds > 0 else { return }
        themeSaveWorkItem?.cancel()
        themeSaveWorkItem = nil
        surfacesSaveWorkItem?.cancel()
        surfacesSaveWorkItem = nil

        let pendingTheme: ThemeConfig? = themeDirty ? theme : nil
        let pendingSurfaces: SurfaceSettings? = surfacesDirty ? surfaces : nil
        themeDirty = false
        surfacesDirty = false
        let themeURL = paths.themeConfigURL
        let surfacesURL = paths.surfaceSettingsURL
        // Serial queue: `sync` also waits for writes that were already queued, so they cannot
        // land after (and overwrite) the values written here.
        Self.persistenceQueue.sync {
            if let pendingTheme {
                JSONFileStore.save(pendingTheme, to: themeURL)
            }
            if let pendingSurfaces {
                JSONFileStore.save(pendingSurfaces, to: surfacesURL)
            }
        }
    }

    /// An unreadable file is moved aside as `.corrupt-<time>` (see `JSONFileStore`) and the
    /// defaults are used, so the next save does not overwrite it.
    private static func loadTheme(from paths: PersistencePaths) -> ThemeConfig? {
        guard var decoded = JSONFileStore.load(ThemeConfig.self, from: paths.themeConfigURL).value else {
            return nil
        }
        if (decoded.configVersion ?? 1) < 2 {
            decoded.configVersion = 2
            decoded.lightPalette = .defaultLight
            decoded.darkPalette = .defaultDark
        }
        return decoded
    }

    private static func loadSurfaces(from paths: PersistencePaths) -> SurfaceSettings? {
        JSONFileStore.load(SurfaceSettings.self, from: paths.surfaceSettingsURL).value
    }
}
