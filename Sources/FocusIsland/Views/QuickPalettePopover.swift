import SwiftUI
import FocusIslandCore

/// The palette button's popover: a small frosted customizer for the active (light or dark)
/// palette. Everything is inline — curated swatches, a saturation × brightness pad, a hue bar and
/// the glass opacity slider — so no separate `NSColorPanel` window is ever opened (a second
/// window used to take focus away from the island and collapse it).
struct QuickPalettePopover: View {
    @ObservedObject var themeManager: ThemeManager
    var isAppleIsland: Bool = false

    /// Which palette color the swatches and the picker edit.
    enum Target: String, CaseIterable, Hashable {
        case accent
        case glow
        case glass
    }

    static let popoverWidth: CGFloat = 268

    /// Ten Apple system accents (light-appearance values), in the system's own order.
    static let swatchHexes: [String] = [
        "#FF3B30", "#FF9500", "#FFCC00", "#34C759", "#00C7BE",
        "#30B0C7", "#007AFF", "#5856D6", "#AF52DE", "#FF2D55"
    ]

    @State private var target: Target = .accent
    /// The picker's own position. Kept apart from the stored RGB color so the hue survives
    /// dragging through gray, white or black (where RGB alone no longer says which hue it was).
    @State private var hsb = PaletteHSB(hue: 0.6, saturation: 0.8, brightness: 0.95)

    private func t(_ zh: String, _ english: String) -> String {
        L10n.t(zh, english, language: themeManager.resolvedLanguage)
    }

    private func label(for target: Target) -> String {
        switch target {
        case .accent: return t("强调色", "Accent")
        case .glow: return t("光晕", "Glow")
        case .glass: return t("玻璃", "Glass")
        }
    }

    private func caption(for target: Target) -> String {
        switch target {
        case .accent: return t("计时弧与按钮", "Ring and buttons")
        case .glow: return t("发光与微光", "Glow and shimmer")
        case .glass: return t("面板玻璃底色", "Panel glass tint")
        }
    }

    private func storedColor(for target: Target) -> RGBAColor {
        let palette = themeManager.activePalette
        switch target {
        case .accent: return palette.accent
        case .glow: return palette.glow
        case .glass: return palette.surfaceTint
        }
    }

    private var currentHex: String {
        PaletteHSB.hexString(storedColor(for: target))
    }

    /// Writes the picker's color to the palette, keeping the stored color's own alpha.
    private func write(_ value: PaletteHSB) {
        let rgb = value.rgb
        let edited = target
        let alpha = Double(storedColor(for: edited).a)
        let color = RGBAColor(r: rgb.r, g: rgb.g, b: rgb.b, a: alpha)
        themeManager.updateActivePalette { palette in
            switch edited {
            case .accent: palette.accent = color
            case .glow: palette.glow = color
            case .glass: palette.surfaceTint = color
            }
        }
    }

    private func setHSB(_ value: PaletteHSB) {
        hsb = value
        write(value)
    }

    /// Moves the picker to the stored color (another target, a swatch, Reset, light / dark switch).
    private func syncPickerFromPalette() {
        hsb = PaletteHSB(storedColor(for: target), fallbackHue: hsb.hue)
    }

    var body: some View {
        let palette = themeManager.activePalette
        let dark = themeManager.effectiveIsDark

        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "paintpalette.fill")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(palette.accent.color)
                Text(t("配色", "Colors"))
                    .font(.system(size: 12.5, weight: .semibold))
                Spacer()
                Text(dark ? t("深色", "Dark") : t("浅色", "Light"))
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color.primary.opacity(0.08)))
                    .help(t("正在编辑当前外观的配色", "Editing the palette of the current appearance"))
            }

            Picker("", selection: $target) {
                ForEach(Target.allCases, id: \.self) { item in
                    Text(label(for: item)).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            swatchRow

            VStack(spacing: 9) {
                saturationBrightnessPad
                hueBar
            }
            .padding(8)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color.primary.opacity(0.05))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [Color.white.opacity(0.30), Color.white.opacity(0.06)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 0.75
                    )
            )

            HStack(spacing: 7) {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(storedColor(for: target).color)
                    .frame(width: 22, height: 16)
                    .overlay(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.18), lineWidth: 0.75)
                    )
                Text(currentHex)
                    .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                    .textSelection(.enabled)
                    .accessibilityLabel(t("十六进制色值 \(currentHex)", "Hex color \(currentHex)"))
                Spacer()
                Text(caption(for: target))
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            if target == .glass {
                glassOpacityRow
                if isAppleIsland {
                    Text(t(
                        "玻璃设置用于菜单栏和边缘浮窗（灵动岛保持纯黑）。",
                        "Glass settings apply to the menu bar and edge panel (the Dynamic Island stays pure black)."
                    ))
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }
            }

            HStack {
                Spacer()
                Button {
                    themeManager.resetCurrentPaletteToDefault()
                } label: {
                    Label(
                        dark ? t("恢复默认黑蓝", "Reset Dark Palette") : t("恢复默认白蓝", "Reset Light Palette"),
                        systemImage: "arrow.uturn.backward"
                    )
                    .font(.system(size: 11, weight: .medium))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(Color.primary.opacity(0.09)))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(14)
        .frame(width: Self.popoverWidth)
        .background(
            ZStack {
                Rectangle().fill(.ultraThinMaterial)
                LinearGradient(
                    colors: [
                        palette.accent.color.opacity(0.12),
                        palette.glow.color.opacity(0.06),
                        Color.clear
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            }
        )
        .onAppear { syncPickerFromPalette() }
        .onChange(of: target) { _, _ in syncPickerFromPalette() }
        // The palette changed from outside the picker (swatch, Reset, light / dark switch): the
        // picker's own writes produce exactly this hex, so they never trigger a re-sync.
        .onChange(of: currentHex) { _, newHex in
            if newHex != hsb.hexString { syncPickerFromPalette() }
        }
    }

    // MARK: - Swatches

    private var swatchRow: some View {
        HStack(spacing: 0) {
            ForEach(Self.swatchHexes, id: \.self) { hex in
                let selected = (currentHex == hex)
                Button {
                    setHSB(PaletteHSB(RGBAColor(hex: hex), fallbackHue: hsb.hue))
                } label: {
                    Circle()
                        .fill(Color(hex: hex))
                        .frame(width: 18, height: 18)
                        .overlay(Circle().strokeBorder(Color.white.opacity(0.35), lineWidth: 0.75))
                        .overlay(
                            Circle()
                                .strokeBorder(Color.primary.opacity(selected ? 0.9 : 0), lineWidth: 1.6)
                                .padding(-3)
                        )
                        .frame(maxWidth: .infinity)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(hex)
                .accessibilityLabel(hex)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .frame(height: 24)
    }

    // MARK: - Saturation × brightness pad

    private var saturationBrightnessPad: some View {
        GeometryReader { geo in
            let size = geo.size
            ZStack {
                ZStack {
                    Rectangle().fill(Color(hue: hsb.hue, saturation: 1, brightness: 1))
                    LinearGradient(colors: [.white, .white.opacity(0)], startPoint: .leading, endPoint: .trailing)
                    LinearGradient(colors: [.black.opacity(0), .black], startPoint: .top, endPoint: .bottom)
                }
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))

                Circle()
                    .fill(hsb.color)
                    .frame(width: 15, height: 15)
                    .overlay(Circle().strokeBorder(Color.white, lineWidth: 2))
                    .shadow(color: .black.opacity(0.4), radius: 2, y: 1)
                    .position(
                        x: CGFloat(hsb.saturation) * size.width,
                        y: CGFloat(1 - hsb.brightness) * size.height
                    )
                    .allowsHitTesting(false)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard size.width > 0, size.height > 0 else { return }
                        var next = hsb
                        next.saturation = PaletteHSB.unit(Double(value.location.x / size.width))
                        next.brightness = 1 - PaletteHSB.unit(Double(value.location.y / size.height))
                        setHSB(next)
                    }
            )
        }
        .frame(height: 112)
        .accessibilityElement()
        .accessibilityLabel(t("饱和度与亮度", "Saturation and brightness"))
        .accessibilityValue("\(Int((hsb.saturation * 100).rounded()))%, \(Int((hsb.brightness * 100).rounded()))%")
    }

    // MARK: - Hue bar

    private var hueBar: some View {
        GeometryReader { geo in
            let width = geo.size.width
            ZStack {
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: (0...12).map { Color(hue: Double($0) / 12, saturation: 1, brightness: 1) },
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(height: 12)

                Circle()
                    .fill(Color(hue: hsb.hue, saturation: 1, brightness: 1))
                    .frame(width: 16, height: 16)
                    .overlay(Circle().strokeBorder(Color.white, lineWidth: 2))
                    .shadow(color: .black.opacity(0.4), radius: 2, y: 1)
                    .position(x: 8 + CGFloat(hsb.hue) * max(0, width - 16), y: geo.size.height * 0.5)
                    .allowsHitTesting(false)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard width > 16 else { return }
                        var next = hsb
                        // Stops just short of 1, which is the same red as 0.
                        next.hue = min(PaletteHSB.unit(Double((value.location.x - 8) / (width - 16))), 0.999)
                        setHSB(next)
                    }
            )
        }
        .frame(height: 16)
        .accessibilityElement()
        .accessibilityLabel(t("色相", "Hue"))
        .accessibilityValue("\(Int((hsb.hue * 360).rounded()))°")
    }

    // MARK: - Glass opacity

    private var glassOpacityRow: some View {
        let opacityBinding = Binding<Double>(
            get: { themeManager.activePalette.glassOpacity },
            set: { value in themeManager.updateActivePalette { $0.glassOpacity = value } }
        )
        return VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(t("玻璃不透明度", "Glass Opacity"))
                Spacer()
                Text("\(Int((opacityBinding.wrappedValue * 100).rounded()))%")
                    .monospacedDigit()
            }
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            Slider(value: opacityBinding, in: PaletteConfig.glassOpacitySliderRange)
                .controlSize(.small)
        }
    }
}

/// A color as the picker holds it: hue, saturation and brightness, each in `0...1` (sRGB).
private struct PaletteHSB: Equatable {
    var hue: Double
    var saturation: Double
    var brightness: Double

    init(hue: Double, saturation: Double, brightness: Double) {
        self.hue = hue
        self.saturation = saturation
        self.brightness = brightness
    }

    /// - Parameter fallbackHue: kept when the color is a gray and so has no hue of its own.
    init(_ color: RGBAColor, fallbackHue: Double) {
        let r = Self.unit(Double(color.r))
        let g = Self.unit(Double(color.g))
        let b = Self.unit(Double(color.b))
        let maxC = max(r, g, b)
        let minC = min(r, g, b)
        let delta = maxC - minC

        var h = fallbackHue
        if delta > 0.000_001 {
            if maxC == r {
                h = ((g - b) / delta).truncatingRemainder(dividingBy: 6)
            } else if maxC == g {
                h = (b - r) / delta + 2
            } else {
                h = (r - g) / delta + 4
            }
            h /= 6
            if h < 0 { h += 1 }
        }
        hue = Self.unit(h)
        saturation = maxC <= 0 ? 0 : delta / maxC
        brightness = maxC
    }

    static func unit(_ value: Double) -> Double {
        value.isFinite ? min(max(value, 0), 1) : 0
    }

    var rgb: (r: Double, g: Double, b: Double) {
        let h = (hue - hue.rounded(.down)) * 6
        let sector = Int(h) % 6
        let f = h - Double(Int(h))
        let v = brightness
        let p = v * (1 - saturation)
        let q = v * (1 - saturation * f)
        let t = v * (1 - saturation * (1 - f))
        switch sector {
        case 0: return (v, t, p)
        case 1: return (q, v, p)
        case 2: return (p, v, t)
        case 3: return (p, q, v)
        case 4: return (t, p, v)
        default: return (v, p, q)
        }
    }

    var color: Color {
        let c = rgb
        return Color(red: c.r, green: c.g, blue: c.b)
    }

    var hexString: String {
        let c = rgb
        return Self.hexString(r: c.r, g: c.g, b: c.b)
    }

    static func hexString(_ color: RGBAColor) -> String {
        hexString(r: Double(color.r), g: Double(color.g), b: Double(color.b))
    }

    static func hexString(r: Double, g: Double, b: Double) -> String {
        func byte(_ value: Double) -> Int { Int((unit(value) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", byte(r), byte(g), byte(b))
    }
}

// MARK: - Inline color picker

/// A color choice that stays inside the form it sits in: a row of curated swatches, and a
/// "Custom" disclosure with the same saturation × brightness pad and hue bar as the palette
/// popover. Used wherever Settings needs a color, so the separate macOS color window (which took
/// focus away and felt out of place) is never opened.
struct InlineColorPicker: View {
    let title: String
    @Binding var color: RGBAColor
    var swatches: [String] = InlineColorPicker.defaultSwatches
    let language: ResolvedLanguage

    /// A light and a dark gray, then the ten Apple system accents.
    static let defaultSwatches: [String] = ["#F2F2F7", "#8E8E93"] + QuickPalettePopover.swatchHexes

    @State private var expanded = false
    /// The pad's own position, so the hue survives dragging through gray (see `PaletteHSB`).
    @State private var hsb = PaletteHSB(hue: 0.6, saturation: 0.8, brightness: 0.95)

    private var currentHex: String { PaletteHSB.hexString(color) }

    private func t(_ zh: String, _ english: String) -> String {
        L10n.t(zh, english, language: language)
    }

    private func set(_ value: PaletteHSB) {
        hsb = value
        let rgb = value.rgb
        let next = RGBAColor(r: rgb.r, g: rgb.g, b: rgb.b, a: color.a)
        if next != color { color = next }
    }

    /// The pad (90) and the hue bar (14), 10 apart, plus the 10 above them.
    private static let customHeight: CGFloat = 124
    private static let expandAnimation = Animation.spring(response: 0.42, dampingFraction: 0.9)

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text(title)
                Spacer(minLength: 8)
                Circle()
                    .fill(color.color)
                    .frame(width: 16, height: 16)
                    .overlay(Circle().strokeBorder(Color.primary.opacity(0.2), lineWidth: 0.5))
                Text(currentHex)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                Button {
                    withAnimation(Self.expandAnimation) { expanded.toggle() }
                } label: {
                    HStack(spacing: 3) {
                        Text(t("自订", "Custom"))
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9, weight: .semibold))
                            .rotationEffect(.degrees(expanded ? 180 : 0))
                    }
                    .font(.system(size: 11.5))
                }
                .buttonStyle(.borderless)
                .help(t("在这里直接调整颜色", "Fine-tune the color right here"))
            }

            HStack(spacing: 0) {
                ForEach(swatches, id: \.self) { hex in
                    let selected = currentHex == hex
                    Button {
                        set(PaletteHSB(RGBAColor(hex: hex), fallbackHue: hsb.hue))
                    } label: {
                        Circle()
                            .fill(Color(hex: hex))
                            .frame(width: 17, height: 17)
                            .overlay(Circle().strokeBorder(Color.primary.opacity(0.18), lineWidth: 0.5))
                            .overlay(
                                Circle()
                                    .strokeBorder(Color.primary.opacity(selected ? 0.85 : 0), lineWidth: 1.6)
                                    .padding(-3)
                            )
                            .frame(maxWidth: .infinity)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(hex)
                    .accessibilityLabel(hex)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .frame(height: 24)
            .padding(.top, 8)

            // Always laid out and revealed by its height, so the row grows smoothly with it
            // (inserting the pad made the row jump to its new height first).
            VStack(spacing: 10) {
                saturationBrightnessPad
                hueBar
            }
            .padding(.top, 10)
            .opacity(expanded ? 1 : 0)
            .offset(y: expanded ? 0 : -10)
            .frame(height: expanded ? Self.customHeight : 0, alignment: .top)
            // Clipped top and bottom only: a knob at either side edge keeps its full circle.
            .mask(Rectangle().padding(EdgeInsets(top: 0, leading: -12, bottom: -4, trailing: -12)))
            .allowsHitTesting(expanded)
            .accessibilityHidden(!expanded)
        }
        .onAppear { hsb = PaletteHSB(color, fallbackHue: hsb.hue) }
        .onChange(of: color) { _, newValue in
            // Changed from outside (a swatch here writes `hsb` first, so this is a no-op then).
            if PaletteHSB.hexString(newValue) != hsb.hexString {
                hsb = PaletteHSB(newValue, fallbackHue: hsb.hue)
            }
        }
    }

    private var saturationBrightnessPad: some View {
        GeometryReader { geo in
            let size = geo.size
            ZStack {
                ZStack {
                    Rectangle().fill(Color(hue: hsb.hue, saturation: 1, brightness: 1))
                    LinearGradient(colors: [.white, .white.opacity(0)], startPoint: .leading, endPoint: .trailing)
                    LinearGradient(colors: [.black.opacity(0), .black], startPoint: .top, endPoint: .bottom)
                }
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                Circle()
                    .fill(hsb.color)
                    .frame(width: 14, height: 14)
                    .overlay(Circle().strokeBorder(Color.white, lineWidth: 2))
                    .shadow(color: .black.opacity(0.4), radius: 2, y: 1)
                    .position(x: CGFloat(hsb.saturation) * size.width, y: CGFloat(1 - hsb.brightness) * size.height)
                    .allowsHitTesting(false)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard size.width > 0, size.height > 0 else { return }
                        var next = hsb
                        next.saturation = PaletteHSB.unit(Double(value.location.x / size.width))
                        next.brightness = 1 - PaletteHSB.unit(Double(value.location.y / size.height))
                        set(next)
                    }
            )
        }
        .frame(height: 90)
        .accessibilityElement()
        .accessibilityLabel(t("饱和度与亮度", "Saturation and brightness"))
    }

    private var hueBar: some View {
        GeometryReader { geo in
            let width = geo.size.width
            ZStack {
                Capsule()
                    .fill(LinearGradient(
                        colors: (0...12).map { Color(hue: Double($0) / 12, saturation: 1, brightness: 1) },
                        startPoint: .leading, endPoint: .trailing))
                    .frame(height: 10)
                Circle()
                    .fill(Color(hue: hsb.hue, saturation: 1, brightness: 1))
                    .frame(width: 14, height: 14)
                    .overlay(Circle().strokeBorder(Color.white, lineWidth: 2))
                    .shadow(color: .black.opacity(0.4), radius: 2, y: 1)
                    .position(x: 7 + CGFloat(hsb.hue) * max(0, width - 14), y: geo.size.height * 0.5)
                    .allowsHitTesting(false)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard width > 14 else { return }
                        var next = hsb
                        next.hue = min(PaletteHSB.unit(Double((value.location.x - 7) / (width - 14))), 0.999)
                        set(next)
                    }
            )
        }
        .frame(height: 14)
        .accessibilityElement()
        .accessibilityLabel(t("色相", "Hue"))
    }
}
