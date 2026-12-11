import Foundation
import SwiftUI
import AppKit

public struct RGBAColor: Codable, Equatable, Sendable {
    public var r: Double
    public var g: Double
    public var b: Double
    public var a: Double

    public init(r: Double, g: Double, b: Double, a: Double = 1.0) {
        self.r = min(max(r, 0), 1)
        self.g = min(max(g, 0), 1)
        self.b = min(max(b, 0), 1)
        self.a = min(max(a, 0), 1)
    }

    /// Goes through the clamping initializer, so a hand-edited `theme_config.json` cannot load a
    /// component outside `0...1`; values already in range read back unchanged.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            r: try c.decode(Double.self, forKey: .r),
            g: try c.decode(Double.self, forKey: .g),
            b: try c.decode(Double.self, forKey: .b),
            a: try c.decode(Double.self, forKey: .a)
        )
    }

    public init(hex: String, alpha: Double = 1.0) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&int)
        let r, g, b: Double
        switch cleaned.count {
        case 6:
            r = Double((int >> 16) & 0xFF) / 255.0
            g = Double((int >> 8) & 0xFF) / 255.0
            b = Double(int & 0xFF) / 255.0
        case 8:
            r = Double((int >> 24) & 0xFF) / 255.0
            g = Double((int >> 16) & 0xFF) / 255.0
            b = Double((int >> 8) & 0xFF) / 255.0
        default:
            r = 0.23
            g = 0.51
            b = 0.96
        }
        self.init(r: r, g: g, b: b, a: alpha)
    }

    public var color: Color {
        Color(red: r, green: g, blue: b, opacity: a)
    }

    public static func from(_ color: Color) -> RGBAColor {
        let ns = NSColor(color).usingColorSpace(.sRGB) ?? NSColor.systemBlue
        return RGBAColor(
            r: Double(ns.redComponent),
            g: Double(ns.greenComponent),
            b: Double(ns.blueComponent),
            a: Double(ns.alphaComponent)
        )
    }

    /// WCAG 2.1 relative luminance in sRGB, in `[0, 1]`.
    public var relativeLuminance: Double {
        func linearize(_ c: Double) -> Double {
            c <= 0.04045 ? (c / 12.92) : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linearize(r) + 0.7152 * linearize(g) + 0.0722 * linearize(b)
    }

    /// WCAG 2.1 contrast ratio against `other`, in `[1, 21]`.
    public func contrastRatio(with other: RGBAColor) -> Double {
        let l1 = relativeLuminance
        let l2 = other.relativeLuminance
        return (max(l1, l2) + 0.05) / (min(l1, l2) + 0.05)
    }

    /// HSV / HSL hue angle in degrees `[0, 360)`. Returns `0` for achromatic colors.
    public var hueDegrees: Double {
        let hi = max(r, max(g, b))
        let lo = min(r, min(g, b))
        let delta = hi - lo
        guard delta > 1e-9 else { return 0 }
        let raw: Double
        if hi == r {
            raw = ((g - b) / delta).truncatingRemainder(dividingBy: 6)
        } else if hi == g {
            raw = ((b - r) / delta) + 2
        } else {
            raw = ((r - g) / delta) + 4
        }
        let degrees = raw * 60
        return degrees < 0 ? degrees + 360 : degrees
    }

    /// Standard source-over alpha composite of `self` (at `alpha`) over an opaque `background`.
    public func blended(alpha: Double, over background: RGBAColor) -> RGBAColor {
        let clamped = min(max(alpha, 0), 1)
        let inv = 1 - clamped
        return RGBAColor(
            r: r * clamped + background.r * inv,
            g: g * clamped + background.g * inv,
            b: b * clamped + background.b * inv,
            a: 1.0
        )
    }

    /// Scales `(r, g, b)` uniformly by `k ∈ [0, 1]` so HSV/HSL hue and HSV saturation stay
    /// mathematically identical while darkening just enough to satisfy WCAG `minRatio` (default 4.5:1)
    /// against `background` (or a translucent capsule tinted by this color when `pillBackgroundAlpha > 0`).
    ///
    /// Results are memoised: light-mode usage rows ask for the same few colors on every redraw,
    /// and each miss costs up to 40 bisection steps with `pow` calls. The cached value is the
    /// exact result of `uncachedDarkenedForContrast`.
    public func darkenedForContrast(
        against background: RGBAColor,
        minRatio: Double = 4.5,
        pillBackgroundAlpha: Double = 0
    ) -> RGBAColor {
        let key = ContrastCacheKey(
            r: r, g: g, b: b, a: a,
            bgR: background.r, bgG: background.g, bgB: background.b, bgA: background.a,
            minRatio: minRatio,
            pillBackgroundAlpha: pillBackgroundAlpha
        )
        if let cached = ContrastCache.shared.value(for: key) { return cached }
        let result = uncachedDarkenedForContrast(
            against: background,
            minRatio: minRatio,
            pillBackgroundAlpha: pillBackgroundAlpha
        )
        ContrastCache.shared.store(result, for: key)
        return result
    }

    /// The bisection itself, without the cache (tests compare the two).
    public func uncachedDarkenedForContrast(
        against background: RGBAColor,
        minRatio: Double = 4.5,
        pillBackgroundAlpha: Double = 0
    ) -> RGBAColor {
        let clampedPill = min(max(pillBackgroundAlpha, 0), 0.95)
        func effectiveBackground(for candidate: RGBAColor) -> RGBAColor {
            clampedPill > 0 ? candidate.blended(alpha: clampedPill, over: background) : background
        }
        if contrastRatio(with: effectiveBackground(for: self)) >= minRatio {
            return self
        }
        var lo = 0.0
        var hi = 1.0
        for _ in 0..<40 {
            let mid = (lo + hi) * 0.5
            let candidate = RGBAColor(r: r * mid, g: g * mid, b: b * mid, a: a)
            if candidate.contrastRatio(with: effectiveBackground(for: candidate)) >= minRatio {
                lo = mid
            } else {
                hi = mid
            }
        }
        return RGBAColor(r: r * lo, g: g * lo, b: b * lo, a: a)
    }
}

/// Plain scalar fields, so a lookup hashes in place without allocating arrays.
private struct ContrastCacheKey: Hashable {
    let r: Double
    let g: Double
    let b: Double
    let a: Double
    let bgR: Double
    let bgG: Double
    let bgB: Double
    let bgA: Double
    let minRatio: Double
    let pillBackgroundAlpha: Double
}

/// Small thread-safe memo for `darkenedForContrast`. Palettes change rarely (a handful of base
/// colors × two backdrops), so the table stays tiny; it is emptied if it ever grows past the
/// limit (for example while dragging a color picker through many values).
private final class ContrastCache: @unchecked Sendable {
    static let shared = ContrastCache()
    private let lock = NSLock()
    private var table: [ContrastCacheKey: RGBAColor] = [:]
    private let limit = 256

    func value(for key: ContrastCacheKey) -> RGBAColor? {
        lock.lock(); defer { lock.unlock() }
        return table[key]
    }

    func store(_ value: RGBAColor, for key: ContrastCacheKey) {
        lock.lock(); defer { lock.unlock() }
        if table.count >= limit { table.removeAll(keepingCapacity: true) }
        table[key] = value
    }
}

public struct PaletteConfig: Codable, Equatable, Sendable {
    public var surfaceTint: RGBAColor
    public var accent: RGBAColor
    public var glow: RGBAColor
    public var glassOpacity: Double
    public var glowIntensity: Double

    public init(
        surfaceTint: RGBAColor,
        accent: RGBAColor,
        glow: RGBAColor,
        glassOpacity: Double,
        glowIntensity: Double
    ) {
        self.surfaceTint = surfaceTint
        self.accent = accent
        self.glow = glow
        self.glassOpacity = min(max(glassOpacity, 0.25), 0.98)
        self.glowIntensity = min(max(glowIntensity, 0.0), 1.0)
    }

    /// Goes through the clamping initializer, so a hand-edited `theme_config.json` cannot load an
    /// opacity or glow outside the range the initializer and the sliders allow.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            surfaceTint: try c.decode(RGBAColor.self, forKey: .surfaceTint),
            accent: try c.decode(RGBAColor.self, forKey: .accent),
            glow: try c.decode(RGBAColor.self, forKey: .glow),
            glassOpacity: try c.decode(Double.self, forKey: .glassOpacity),
            glowIntensity: try c.decode(Double.self, forKey: .glowIntensity)
        )
    }

    /// Range offered by the glass opacity sliders (Settings › Appearance and the quick palette).
    public static let glassOpacitySliderRange: ClosedRange<Double> = 0.35...0.95

    /// Base accent/alert colors used by the usage list on dark backgrounds (unchanged in dark mode).
    public static let usageWarningColor = RGBAColor(hex: "#FBBF24")
    public static let usageCriticalColor = RGBAColor(hex: "#F87171")
    public static let usageRetryColor = RGBAColor(hex: "#FF9500")
    /// Light-mode pill fill opacity for Connect / Retry buttons (keeps text WCAG AA >= 4.5:1 inside the capsule).
    public static let lightActionPillOpacity: Double = 0.14

    /// Reference light surface used when darkening text for WCAG AA readability.
    /// Uses the darker of `defaultLight.surfaceTint` (`#EAF3FF`) and `surfaceTint` (when light) so
    /// text meets 4.5:1 on both white and the ice-blue liquid glass surface.
    public var lightModeTextBackdrop: RGBAColor {
        let defaultIce = Self.defaultLight.surfaceTint
        if surfaceTint.relativeLuminance >= 0.5 && surfaceTint.relativeLuminance < defaultIce.relativeLuminance {
            return surfaceTint
        }
        return defaultIce
    }

    /// Text/bar color for a quota row in `AIUsageListView`. Dark mode is unchanged; light mode
    /// darkens the same hue to meet WCAG AA (4.5:1) against the light glass surface.
    public func usageListTextColor(for alertLevel: AlertLevel, isDark: Bool) -> RGBAColor {
        let base: RGBAColor
        switch alertLevel {
        case .normal: base = glow
        case .warning: base = Self.usageWarningColor
        case .critical: base = Self.usageCriticalColor
        }
        guard !isDark else { return base }
        return base.darkenedForContrast(against: lightModeTextBackdrop, minRatio: 4.5)
    }

    /// Button text/tint color for Connect / Retry rows in `AIUsageListView`. Dark mode is unchanged;
    /// light mode preserves the hue while ensuring >= 4.5:1 contrast even inside the tinted capsule.
    public func usageListActionColor(isError: Bool, isDark: Bool) -> RGBAColor {
        let base = isError ? Self.usageRetryColor : glow
        guard !isDark else { return base }
        return base.darkenedForContrast(
            against: lightModeTextBackdrop,
            minRatio: 4.5,
            pillBackgroundAlpha: Self.lightActionPillOpacity
        )
    }

    /// Default Light Theme: Crystal White-Blue (Translucent Ice & Sapphire)
    public static let defaultLight = PaletteConfig(
        surfaceTint: RGBAColor(hex: "#EAF3FF"),
        accent: RGBAColor(hex: "#1D6BFF"),
        glow: RGBAColor(hex: "#38BDF8"),
        glassOpacity: 0.42,
        glowIntensity: 0.65
    )

    /// Default Dark Theme: Crystal Black-Blue (Obsidian Glass & Cobalt)
    public static let defaultDark = PaletteConfig(
        surfaceTint: RGBAColor(hex: "#060D1E"),
        accent: RGBAColor(hex: "#3B82F6"),
        glow: RGBAColor(hex: "#60A5FA"),
        glassOpacity: 0.50,
        glowIntensity: 0.80
    )
}

public enum AppearancePreference: String, Codable, CaseIterable, Sendable {
    case system
    case light
    case dark

    public func displayName(language: ResolvedLanguage) -> String {
        switch self {
        case .system: return L10n.t("跟随系统", "System", language: language)
        case .light: return L10n.t("浅色 (白蓝)", "Light", language: language)
        case .dark: return L10n.t("深色 (黑蓝)", "Dark", language: language)
        }
    }

    public func displayName(english: Bool) -> String {
        displayName(language: english ? .english : .zhHans)
    }

    /// AppKit appearance for title bars and popover frames, which `.preferredColorScheme` on the
    /// SwiftUI content does not reach. `nil` follows the system.
    public var appKitAppearanceName: NSAppearance.Name? {
        switch self {
        case .system: return nil
        case .light: return .aqua
        case .dark: return .darkAqua
        }
    }

    public var nsAppearance: NSAppearance? {
        appKitAppearanceName.flatMap { NSAppearance(named: $0) }
    }
}

public struct ThemeConfig: Codable, Equatable, Sendable {
    public var configVersion: Int?
    public var appearance: AppearancePreference
    public var lightPalette: PaletteConfig
    public var darkPalette: PaletteConfig

    public init(
        configVersion: Int? = 2,
        appearance: AppearancePreference = .system,
        lightPalette: PaletteConfig = .defaultLight,
        darkPalette: PaletteConfig = .defaultDark
    ) {
        self.configVersion = configVersion
        self.appearance = appearance
        self.lightPalette = lightPalette
        self.darkPalette = darkPalette
    }

    private enum CodingKeys: String, CodingKey {
        case configVersion
        case appearance
        case lightPalette
        case darkPalette
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.configVersion = (try? container.decodeIfPresent(Int.self, forKey: .configVersion)) ?? nil
        self.appearance = (try? container.decodeIfPresent(AppearancePreference.self, forKey: .appearance)) ?? .system
        self.lightPalette = (try? container.decodeIfPresent(PaletteConfig.self, forKey: .lightPalette)) ?? .defaultLight
        self.darkPalette = (try? container.decodeIfPresent(PaletteConfig.self, forKey: .darkPalette)) ?? .defaultDark
    }
}
