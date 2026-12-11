import SwiftUI
import FocusIslandCore

/// Settings rows whose behavior is easier to show than to describe. Each one has a small
/// animated demo behind an info button.
enum SettingsFeaturePreview: String, Identifiable {
    case islandCoexistence
    case hoverToExpand
    case islandGestures
    case completionAlert
    case legacyNotch
    case floatingEdgeHUD

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .islandCoexistence: return "rectangle.3.group"
        case .hoverToExpand: return "cursorarrow.motionlines"
        case .islandGestures: return "hand.tap"
        case .completionAlert: return "checkmark.circle"
        case .legacyNotch: return "macbook"
        case .floatingEdgeHUD: return "sidebar.left"
        }
    }

    func title(english: Bool) -> String {
        switch self {
        case .islandCoexistence:
            return L10n.t("位置与系统岛共存", "Position & Coexistence", english: english)
        case .hoverToExpand:
            return L10n.t("悬停自动展开", "Hover to Expand", english: english)
        case .islandGestures:
            return L10n.t("交互手势", "Interaction Gestures", english: english)
        case .completionAlert:
            return L10n.t("完成卡片", "Completion Card", english: english)
        case .legacyNotch:
            return L10n.t("屏幕硬件形态", "Display Style", english: english)
        case .floatingEdgeHUD:
            return L10n.t("屏幕边缘磁吸浮窗", "Screen-Edge Panel", english: english)
        }
    }

    func detail(english: Bool) -> String {
        switch self {
        case .islandCoexistence:
            return L10n.t(
                "FocusIsland 不会盖住系统自己的灵动岛：有音乐或摄像头时让出中间，缩到旁边；进入全屏、菜单栏隐藏后，系统岛消失，它再回到中间。",
                "FocusIsland never covers the system’s Dynamic Island. It moves to a side bubble while music or the camera is active, and returns to the center in full screen once the menu bar hides.",
                english: english
            )
        case .hoverToExpand:
            return L10n.t(
                "打开后，鼠标停在专注岛上约 0.25 秒就会展开小卡；移开约 0.4 秒后自动收起。关闭时需要点一下才展开。",
                "When enabled, hovering over Dynamic Island for about 0.25s opens the compact card, and it closes about 0.4s after the pointer leaves. When off, click to open.",
                english: english
            )
        case .islandGestures:
            return L10n.t(
                "这些操作在专注岛上看不出来，但随时可用。触屏上的长按等同于右键。",
                "These gestures aren’t shown on Dynamic Island, but they always work. On a touchscreen, press and hold to right-click.",
                english: english
            )
        case .completionAlert:
            return L10n.t(
                "一个阶段结束时，专注岛会落下这张卡片，可以直接开始下一阶段；约 20 秒无操作后自动收起，此时不再重复发送系统通知。",
                "When a phase ends, this card appears from Dynamic Island so you can start the next phase right away. It auto-dismisses after about 20s and skips duplicate system notifications.",
                english: english
            )
        case .legacyNotch:
            return L10n.t(
                "OLED 机型的摄像头是一颗悬浮药丸，专注岛与屏幕顶边留有间隙；刘海屏机型则与顶边融为一体。一般保持自动识别即可，也可以手动切换预览。",
                "OLED models have a floating camera pill, so Dynamic Island sits below the top edge; notched models blend flush into the bezel. Auto-detection works for most Macs, or you can switch manually to preview.",
                english: english
            )
        case .floatingEdgeHUD:
            return L10n.t(
                "把面板拖到屏幕左右边缘会吸附并收成一条 3pt 的呼吸蓝条，鼠标移过去再滑出完整面板。也可以让蓝条在空闲时完全隐身。",
                "Drag the panel to a left or right screen edge to snap it into a 3pt pulsing blue strip; hover over it to slide out the full panel. You can also hide the strip when idle.",
                english: english
            )
        }
    }
}

// MARK: - Popover

struct FeaturePreviewPopover: View {
    let feature: SettingsFeaturePreview
    let isEnglish: Bool
    let palette: PaletteConfig
    var onLivePreview: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                Image(systemName: feature.symbol)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(palette.accent.color)
                Text(feature.title(english: isEnglish))
                    .font(.system(size: 13, weight: .semibold))
            }

            demo

            Text(feature.detail(english: isEnglish))
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(width: 336)
    }

    @ViewBuilder
    private var demo: some View {
        switch feature {
        case .islandCoexistence:
            CoexistenceDemo(isEnglish: isEnglish, palette: palette)
        case .hoverToExpand:
            HoverExpandDemo(isEnglish: isEnglish, palette: palette)
        case .islandGestures:
            GesturesDemo(isEnglish: isEnglish, palette: palette)
        case .completionAlert:
            CompletionAlertDemo(isEnglish: isEnglish, palette: palette, onLivePreview: onLivePreview)
        case .legacyNotch:
            LegacyNotchDemo(isEnglish: isEnglish, palette: palette)
        case .floatingEdgeHUD:
            EdgeHUDDemo(isEnglish: isEnglish, palette: palette)
        }
    }
}

/// The info button that sits beside a settings row and opens its demo.
struct FeatureDetailButton: View {
    let feature: SettingsFeaturePreview
    let isEnglish: Bool
    let palette: PaletteConfig
    var onLivePreview: (() -> Void)?

    @State private var isPresented = false

    init(
        feature: SettingsFeaturePreview,
        isEnglish: Bool,
        palette: PaletteConfig,
        onLivePreview: (() -> Void)? = nil
    ) {
        self.feature = feature
        self.isEnglish = isEnglish
        self.palette = palette
        self.onLivePreview = onLivePreview
    }

    var body: some View {
        Button {
            isPresented.toggle()
        } label: {
            Image(systemName: "info.circle")
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(L10n.t("查看演示", "See how it works", english: isEnglish))
        .accessibilityLabel(L10n.t("查看「\(feature.title(english: isEnglish))」演示", "Preview \(feature.title(english: isEnglish))", english: isEnglish))
        .popover(isPresented: $isPresented, arrowEdge: .trailing) {
            FeaturePreviewPopover(
                feature: feature,
                isEnglish: isEnglish,
                palette: palette,
                onLivePreview: onLivePreview
            )
        }
    }
}

// MARK: - Shared Mini Pieces
//
// The demos are drawn at half the real size: a 40pt menu bar becomes 20pt, the 149 x 37.5pt
// pill 74.5 x 18.75pt, the 33pt side bubble 16.5pt and its 7.5pt gap 3.75pt.

private enum Mini {
    static let menuBarHeight: CGFloat = 20
    static let pillSize = CGSize(width: 74.5, height: 18.75)
    static let pillTop: CGFloat = 3
    static let pillOffsetX: CGFloat = 3.5
    static let cutoutSize = CGSize(width: 29.5, height: 9)
    static let cutoutTop: CGFloat = 7
    static let bubbleDiameter: CGFloat = 16.5
    static let bubbleTop: CGFloat = 3.25
    static let bubbleOffsetX: CGFloat = 44.5
    static let systemMusicSize = CGSize(width: 66.5, height: 16.5)
    static let systemMusicOffsetX: CGFloat = -0.875
}

/// A small MacBook screen top: wallpaper, optional full-screen app, menu bar, camera cutout.
private struct MiniScreen<Content: View>: View {
    var height: CGFloat = 96
    var showsMenuBar: Bool = true
    var fullScreenApp: Bool = false
    var showsCutout: Bool = true
    @ViewBuilder var content: () -> Content

    var body: some View {
        ZStack(alignment: .top) {
            LinearGradient(
                colors: [
                    Color(red: 0.14, green: 0.24, blue: 0.50),
                    Color(red: 0.38, green: 0.22, blue: 0.52)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            // A full-screen app covers the wallpaper and the menu bar's place.
            ZStack(alignment: .top) {
                Color(white: 0.12)
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(0..<4, id: \.self) { index in
                        Capsule()
                            .fill(Color.white.opacity(0.10))
                            .frame(width: index.isMultiple(of: 2) ? 150 : 104, height: 4)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 16)
                .padding(.top, Mini.menuBarHeight + 14)
            }
            .opacity(fullScreenApp ? 1 : 0)

            HStack(spacing: 5) {
                Image(systemName: "apple.logo")
                    .font(.system(size: 7.5))
                ForEach(0..<3, id: \.self) { _ in
                    Capsule().frame(width: 15, height: 2.5)
                }
                Spacer()
                ForEach(0..<3, id: \.self) { _ in
                    Circle().frame(width: 4.5, height: 4.5)
                }
            }
            .foregroundStyle(Color.white.opacity(0.72))
            .padding(.horizontal, 9)
            .frame(height: Mini.menuBarHeight)
            .background(Color.black.opacity(0.34))
            .offset(y: showsMenuBar ? 0 : -Mini.menuBarHeight)
            .opacity(showsMenuBar ? 1 : 0)

            if showsCutout {
                Capsule()
                    .fill(Color.black)
                    .frame(width: Mini.cutoutSize.width, height: Mini.cutoutSize.height)
                    .padding(.top, Mini.cutoutTop)
            }

            content()
        }
        .frame(maxWidth: .infinity)
        .frame(height: height)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.18), lineWidth: 1)
        )
    }
}

private struct MiniPointer: View {
    var body: some View {
        Image(systemName: "cursorarrow")
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.75), radius: 1.2, y: 0.5)
    }
}

/// One step of a looping demo. Throws when the popover closes and its task is cancelled.
private func demoPause(_ seconds: Double) async throws {
    try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
}

/// What the collapsed pill shows: the tag's color dot on the short left wing, time on the right
/// one. Progress is drawn by the pill's outline, not by a second ring around the dot.
private struct MiniPillContent: View {
    let palette: PaletteConfig
    var time: String = "25:00"

    var body: some View {
        HStack(spacing: 0) {
            Circle()
                .fill(palette.accent.color)
                .frame(width: 4.5, height: 4.5)
                .frame(width: 19)

            Spacer().frame(width: Mini.cutoutSize.width)

            Text(time)
                .font(.system(size: 6.5, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.white)
                .lineLimit(1)
                .fixedSize()
                .frame(width: 26)
        }
        .frame(width: Mini.pillSize.width, height: Mini.pillSize.height)
    }
}

private struct DemoCaption: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(Color.primary.opacity(0.82))
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, minHeight: 28, alignment: .topLeading)
    }
}

// MARK: - Slot & Co-Existence

private struct CoexistenceDemo: View {
    enum Mode: String, CaseIterable, Identifiable {
        case idle
        case music
        case fullScreen
        case hoverTop

        var id: String { rawValue }

        func title(english: Bool) -> String {
            switch self {
            case .idle: return L10n.t("空闲", "Idle", english: english)
            case .music: return L10n.t("音乐", "Music", english: english)
            case .fullScreen: return L10n.t("全屏", "Full Screen", english: english)
            case .hoverTop: return L10n.t("悬停顶部", "Hover Top", english: english)
            }
        }

        func caption(english: Bool) -> String {
            switch self {
            case .idle:
                return L10n.t(
                    "桌面空闲：没有系统岛，FocusIsland 的药丸包住摄像头，占据中间。",
                    "Idle desktop: No system island, so FocusIsland wraps the camera in the center.",
                    english: english
                )
            case .music:
                return L10n.t(
                    "播放音乐：系统音乐岛占中间，FocusIsland 缩成右侧 33pt 圆形副岛，间距 7.5pt。",
                    "Music playing: The system island takes the center, and FocusIsland moves to a 33pt side bubble 7.5pt to the right.",
                    english: english
                )
            case .fullScreen:
                return L10n.t(
                    "全屏：菜单栏和系统岛都隐藏了，即使音乐还在播，FocusIsland 也回到中间。",
                    "Full screen: With the menu bar and system island hidden, FocusIsland returns to the center even while music plays.",
                    english: english
                )
            case .hoverTop:
                return L10n.t(
                    "全屏时鼠标移到顶部：菜单栏和系统岛滑出来，FocusIsland 立即让回右侧副岛。",
                    "Hover top in full screen: The menu bar and system island slide back in, and FocusIsland yields to the side bubble.",
                    english: english
                )
            }
        }
    }

    let isEnglish: Bool
    let palette: PaletteConfig

    @State private var mode: Mode = .idle

    private var systemIslandVisible: Bool { mode == .music || mode == .hoverTop }
    private var menuBarVisible: Bool { mode != .fullScreen }
    private var isFullScreen: Bool { mode == .fullScreen || mode == .hoverTop }

    var body: some View {
        let bubble = systemIslandVisible

        VStack(alignment: .leading, spacing: 8) {
            MiniScreen(showsMenuBar: menuBarVisible, fullScreenApp: isFullScreen) {
                systemMusicIsland
                    .opacity(systemIslandVisible ? 1 : 0)
                    .scaleEffect(systemIslandVisible ? 1 : 0.55)
                    .offset(x: Mini.systemMusicOffsetX)
                    .padding(.top, Mini.bubbleTop)

                ZStack {
                    Capsule().fill(Color.black)
                    Capsule().strokeBorder(Color.white.opacity(0.20), lineWidth: 0.6)
                    // Progress in the tag's color: along the pill outline, or around the bubble.
                    Capsule()
                        .trim(from: 0, to: 0.62)
                        .stroke(palette.accent.color, style: StrokeStyle(lineWidth: 0.9, lineCap: .round))
                        .padding(0.6)
                        .opacity(bubble ? 0 : 1)
                    Capsule()
                        .trim(from: 0, to: 0.62)
                        .stroke(palette.accent.color, style: StrokeStyle(lineWidth: 1.1, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .padding(1)
                        .opacity(bubble ? 1 : 0)
                    MiniPillContent(palette: palette, time: "45:00")
                        .opacity(bubble ? 0 : 1)
                    // The side bubble has room for whole minutes only.
                    Text("45m")
                        .font(.system(size: 5.8, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .fixedSize()
                        .opacity(bubble ? 1 : 0)
                }
                .frame(
                    width: bubble ? Mini.bubbleDiameter : Mini.pillSize.width,
                    height: bubble ? Mini.bubbleDiameter : Mini.pillSize.height
                )
                .clipShape(Capsule())
                .offset(x: bubble ? Mini.bubbleOffsetX : Mini.pillOffsetX)
                .padding(.top, bubble ? Mini.bubbleTop : Mini.pillTop)

                MiniPointer()
                    .offset(x: mode == .hoverTop ? -72 : -96, y: mode == .hoverTop ? 3 : 62)
                    .opacity(mode == .hoverTop ? 1 : 0)
            }
            .animation(.spring(duration: 0.38, bounce: 0.14), value: mode)

            HStack(spacing: 5) {
                ForEach(Mode.allCases) { option in
                    let selected = (mode == option)
                    Button {
                        mode = option
                    } label: {
                        Text(option.title(english: isEnglish))
                            .font(.system(size: 10.5, weight: selected ? .semibold : .medium))
                            .lineLimit(1)
                            .fixedSize()
                            .foregroundStyle(selected ? Color.white : Color.primary.opacity(0.8))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(
                                Capsule().fill(selected ? palette.accent.color : Color.primary.opacity(0.08))
                            )
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
                Spacer(minLength: 0)
            }

            DemoCaption(text: mode.caption(english: isEnglish))
        }
    }

    /// The system's Music island: album art on the left, level bars on the right.
    private var systemMusicIsland: some View {
        HStack(spacing: 0) {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [Color(red: 0.98, green: 0.36, blue: 0.45), Color(red: 0.99, green: 0.62, blue: 0.30)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .frame(width: 8.5, height: 8.5)
            Spacer()
            HStack(alignment: .center, spacing: 1.2) {
                ForEach([4.0, 8.0, 5.5, 9.0, 3.5], id: \.self) { barHeight in
                    Capsule()
                        .fill(Color(red: 0.99, green: 0.50, blue: 0.40))
                        .frame(width: 1.3, height: barHeight)
                }
            }
        }
        .padding(.horizontal, 5.5)
        .frame(width: Mini.systemMusicSize.width, height: Mini.systemMusicSize.height)
        .background(Capsule().fill(Color.black))
    }
}

// MARK: - Hover to Expand

private struct HoverExpandDemo: View {
    let isEnglish: Bool
    let palette: PaletteConfig

    @State private var pointerOnIsland = false
    @State private var expanded = false

    private static let cardSize = CGSize(width: 156, height: 68)

    var body: some View {
        MiniScreen(height: 108) {
            ZStack(alignment: .top) {
                RoundedRectangle(cornerRadius: expanded ? 14 : Mini.pillSize.height * 0.5, style: .continuous)
                    .fill(Color.black)
                MiniPillContent(palette: palette)
                    .opacity(expanded ? 0 : 1)
                miniCompactCard
                    .frame(width: Self.cardSize.width, height: Self.cardSize.height)
                    .opacity(expanded ? 1 : 0)
                    .scaleEffect(expanded ? 1 : 0.9, anchor: .top)
            }
            .frame(
                width: expanded ? Self.cardSize.width : Mini.pillSize.width,
                height: expanded ? Self.cardSize.height : Mini.pillSize.height,
                alignment: .top
            )
            .clipShape(
                RoundedRectangle(cornerRadius: expanded ? 14 : Mini.pillSize.height * 0.5, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: expanded ? 14 : Mini.pillSize.height * 0.5, style: .continuous)
                    .strokeBorder(
                        pointerOnIsland ? palette.glow.color.opacity(0.65) : Color.white.opacity(0.18),
                        lineWidth: 0.7
                    )
            )
            .offset(x: expanded ? 0 : Mini.pillOffsetX)
            .padding(.top, expanded ? 1 : Mini.pillTop)

            MiniPointer()
                .offset(x: pointerOnIsland ? 26 : 104, y: pointerOnIsland ? 9 : 80)
        }
        .task {
            do {
                // One loop is 4.30s.
                while true {
                    try await demoPause(0.25)
                    withAnimation(.easeInOut(duration: 0.42)) { pointerOnIsland = true }
                    // 0.42s glide, then a 0.42s hover dwell.
                    try await demoPause(0.84)
                    withAnimation(.spring(duration: 0.34, bounce: 0.16)) { expanded = true }
                    // 0.34s expand, then 1.35s to read the card.
                    try await demoPause(1.69)
                    withAnimation(.easeInOut(duration: 0.42)) { pointerOnIsland = false }
                    // 0.42s glide away, then the real 0.38s leave delay.
                    try await demoPause(0.80)
                    withAnimation(.spring(duration: 0.32, bounce: 0.04)) { expanded = false }
                    // 0.32s collapse, then a 0.40s breath.
                    try await demoPause(0.72)
                }
            } catch {
                // The popover closed.
            }
        }
    }

    private var miniCompactCard: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                HStack(spacing: 3) {
                    Circle().fill(palette.accent.color).frame(width: 3.5, height: 3.5)
                    Text(L10n.t("专注", "Focus", english: isEnglish))
                        .font(.system(size: 7, weight: .semibold))
                        .foregroundStyle(.white)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Spacer().frame(width: Mini.cutoutSize.width + 4)
                Text("25:00")
                    .font(.system(size: 8, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .frame(height: Mini.pillSize.height)

            HStack(spacing: 4) {
                miniRoundButton("arrow.counterclockwise")
                HStack(spacing: 3) {
                    Image(systemName: "play.fill").font(.system(size: 5.5, weight: .bold))
                    Text(L10n.t("开始", "Start", english: isEnglish)).font(.system(size: 7, weight: .semibold))
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .frame(height: 15)
                .background(
                    Capsule().fill(
                        LinearGradient(
                            colors: [palette.accent.color, palette.glow.color],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                )
                miniRoundButton("forward.end.fill")
                miniRoundButton("chevron.down")
            }
            .padding(.top, 3)

            HStack(spacing: 3) {
                ForEach(["25m", "45m", "60m", "100m"], id: \.self) { label in
                    Text(label)
                        .font(.system(size: 6, weight: .medium))
                        .foregroundStyle(.white.opacity(label == "25m" ? 1 : 0.7))
                        .frame(maxWidth: .infinity)
                        .frame(height: 10)
                        .background(
                            Capsule().fill(label == "25m" ? palette.accent.color.opacity(0.55) : Color.white.opacity(0.10))
                        )
                }
            }
            .padding(.top, 5)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .padding(.bottom, 6)
    }

    private func miniRoundButton(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 5.5, weight: .semibold))
            .foregroundStyle(.white.opacity(0.9))
            .frame(width: 15, height: 15)
            .background(Circle().fill(Color.white.opacity(0.14)))
    }
}

// MARK: - Gestures

private struct GesturesDemo: View {
    struct Row: Identifiable {
        let id: Int
        let keys: [String]
        let joiner: String
        let symbol: String
        let result: String
    }

    let isEnglish: Bool
    let palette: PaletteConfig

    private var rows: [Row] {
        func t(_ zh: String, _ english: String) -> String { L10n.t(zh, english, english: isEnglish) }
        return [
            Row(id: 0, keys: [t("单击", "Click"), t("轻点", "Tap")], joiner: "/",
                symbol: "rectangle.compress.vertical", result: t("小卡", "Compact Card")),
            Row(id: 1, keys: ["⌄"], joiner: "/",
                symbol: "rectangle.expand.vertical", result: t("完整面板", "Full Dashboard")),
            Row(id: 2, keys: [t("右键", "Right-Click"), t("长按 0.5 秒", "Hold 0.5s")], joiner: "/",
                symbol: "filemenu.and.selection", result: t("菜单", "Menu")),
            Row(id: 3, keys: ["⌥ Option", t("单击", "Click")], joiner: "+",
                symbol: "playpause.fill", result: t("开始 / 暂停", "Start/Pause")),
            Row(id: 4, keys: [t("上滑", "Swipe Up"), "Esc", t("点外部", "Click Outside")], joiner: "/",
                symbol: "chevron.up.circle", result: t("收起", "Collapse"))
        ]
    }

    var body: some View {
        VStack(spacing: 0) {
            ForEach(rows) { row in
                HStack(spacing: 4) {
                    ForEach(Array(row.keys.enumerated()), id: \.offset) { index, key in
                        if index > 0 {
                            Text(row.joiner)
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(.tertiary)
                        }
                        keycap(key)
                    }
                    Spacer(minLength: 4)
                    Image(systemName: "arrow.right")
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(.tertiary)
                    HStack(spacing: 4) {
                        Image(systemName: row.symbol)
                            .font(.system(size: 9.5))
                            .foregroundStyle(palette.accent.color)
                            .frame(width: 13)
                        Text(row.result)
                            .font(.system(size: 10.5, weight: .semibold))
                            .lineLimit(1)
                            .fixedSize()
                    }
                    .frame(width: 106, alignment: .leading)
                }
                .padding(.vertical, 6)
                if row.id < rows.count - 1 {
                    Divider().opacity(0.6)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 3)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.primary.opacity(0.05))
        )
    }

    private func keycap(_ label: String) -> some View {
        Text(label)
            .font(.system(size: 10, weight: .medium, design: .rounded))
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 5.5)
            .padding(.vertical, 2.5)
            .background(
                RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                    .fill(Color.primary.opacity(0.07))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.20), lineWidth: 0.8)
            )
            .shadow(color: Color.black.opacity(0.10), radius: 0, y: 1)
    }
}

// MARK: - Completion Card

private struct CompletionAlertDemo: View {
    let isEnglish: Bool
    let palette: PaletteConfig
    var onLivePreview: (() -> Void)?

    @State private var dropped = false

    private static let cardSize = CGSize(width: 232, height: 88)
    private static let green = Color(red: 0.20, green: 0.83, blue: 0.60)

    private func t(_ zh: String, _ english: String) -> String {
        L10n.t(zh, english, english: isEnglish)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            MiniScreen(height: 112) {
                ZStack(alignment: .top) {
                    RoundedRectangle(cornerRadius: dropped ? 18 : Mini.pillSize.height * 0.5, style: .continuous)
                        .fill(Color.black)
                    MiniPillContent(palette: palette)
                        .opacity(dropped ? 0 : 1)
                    miniCard
                        .frame(width: Self.cardSize.width, height: Self.cardSize.height)
                        .opacity(dropped ? 1 : 0)
                        .scaleEffect(dropped ? 1 : 0.9, anchor: .top)
                }
                .frame(
                    width: dropped ? Self.cardSize.width : Mini.pillSize.width,
                    height: dropped ? Self.cardSize.height : Mini.pillSize.height,
                    alignment: .top
                )
                .clipShape(
                    RoundedRectangle(cornerRadius: dropped ? 18 : Mini.pillSize.height * 0.5, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: dropped ? 18 : Mini.pillSize.height * 0.5, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.7)
                )
                .offset(x: dropped ? 0 : Mini.pillOffsetX)
                .padding(.top, dropped ? 1 : Mini.pillTop)
            }
            .task {
                do {
                    // One loop is 3.60s.
                    while true {
                        try await demoPause(0.35)
                        withAnimation(.spring(duration: 0.38, bounce: 0.16)) { dropped = true }
                        // 0.38s drop, then 2.1s to read the card.
                        try await demoPause(2.48)
                        withAnimation(.spring(duration: 0.32, bounce: 0.04)) { dropped = false }
                        // 0.32s collapse, then a 0.45s pause.
                        try await demoPause(0.77)
                    }
                } catch {
                    // The popover closed.
                }
            }

            HStack {
                Button {
                    onLivePreview?()
                } label: {
                    Label(t("在专注岛上真机预览", "Preview on Island"), systemImage: "play.circle")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(onLivePreview == nil)

                if onLivePreview == nil {
                    Text(t("需先开启学习计时器、专注岛和完成卡片", "Enable Study Timer, Dynamic Island, and Completion Card first."))
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var miniCard: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                HStack(spacing: 3) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(Self.green)
                    Text(t("专注完成", "Focus Complete"))
                        .font(.system(size: 8, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .fixedSize()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Spacer().frame(width: Mini.cutoutSize.width + 4)
                HStack(spacing: 3) {
                    Circle().fill(palette.accent.color).frame(width: 4, height: 4)
                    Text("Math · 25m")
                        .font(.system(size: 7.5, weight: .medium, design: .rounded))
                        .foregroundStyle(.white.opacity(0.86))
                        .lineLimit(1)
                        .fixedSize()
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .frame(height: Mini.pillSize.height + 4)

            Text(t("今日 50m · 2 段 · 接下来：短休息 5m", "Today 50m · 2 sessions · Next: Short Break 5m"))
                .font(.system(size: 7.5))
                .foregroundStyle(.white.opacity(0.62))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 5)

            Spacer(minLength: 5)

            HStack(spacing: 5) {
                HStack(spacing: 3) {
                    Image(systemName: "play.fill").font(.system(size: 6, weight: .bold))
                    Text(t("开始短休息", "Start Short Break")).font(.system(size: 8, weight: .semibold))
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .frame(height: 19)
                .background(
                    Capsule().fill(
                        LinearGradient(
                            colors: [palette.accent.color, palette.glow.color],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                )
                Text(t("稍后", "Later"))
                    .font(.system(size: 8, weight: .medium))
                    .foregroundStyle(.white.opacity(0.9))
                    .frame(width: 40, height: 19)
                    .background(Capsule().fill(Color.white.opacity(0.14)))
                Image(systemName: "rectangle.expand.vertical")
                    .font(.system(size: 7, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.9))
                    .frame(width: 19, height: 19)
                    .background(Circle().fill(Color.white.opacity(0.14)))
            }
        }
        .padding(.horizontal, 11)
        .padding(.bottom, 9)
    }
}

// MARK: - Hardware Style

private struct LegacyNotchDemo: View {
    enum Style: String, CaseIterable, Identifiable {
        case floatingPill
        case notch

        var id: String { rawValue }
    }

    let isEnglish: Bool
    let palette: PaletteConfig

    @State private var style: Style = .floatingPill

    private func t(_ zh: String, _ english: String) -> String {
        L10n.t(zh, english, english: isEnglish)
    }

    // Half of the real notch layout: 184pt notch, two 64pt ears, 20pt of top fillets (332pt wide).
    // As tall as the drawn menu bar, so its bottom edge sits flush with it.
    private static let notchSize = CGSize(width: 166, height: Mini.menuBarHeight)
    private static let notchHardwareWidth: CGFloat = 92

    var body: some View {
        let isNotch = (style == .notch)

        VStack(alignment: .leading, spacing: 8) {
            Picker("", selection: $style) {
                Text(t("OLED 悬浮药丸", "Floating Pill")).tag(Style.floatingPill)
                Text(t("刘海贴顶", "Classic Notch")).tag(Style.notch)
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            MiniScreen(height: 84, showsCutout: false) {
                // Floating pill: a gap of wallpaper stays visible above it.
                ZStack {
                    Capsule().fill(Color.black)
                    Capsule().strokeBorder(Color.white.opacity(0.20), lineWidth: 0.6)
                    // Progress in the tag's color along the pill outline.
                    Capsule()
                        .trim(from: 0, to: 0.62)
                        .stroke(palette.accent.color, style: StrokeStyle(lineWidth: 0.9, lineCap: .round))
                        .padding(0.6)
                    MiniPillContent(palette: palette)
                }
                .frame(width: Mini.pillSize.width, height: Mini.pillSize.height)
                .offset(x: Mini.pillOffsetX)
                .padding(.top, Mini.pillTop)
                .opacity(isNotch ? 0 : 1)
                .scaleEffect(isNotch ? 0.92 : 1, anchor: .top)

                // Classic notch: melts into the top edge, content on the two ears.
                ZStack {
                    AppleNotchShape(topCornerRadius: 5, bottomCornerRadius: 7.5)
                        .fill(Color.black)
                    HStack(spacing: 0) {
                        HStack(spacing: 2.5) {
                            Circle().fill(palette.accent.color).frame(width: 3.5, height: 3.5)
                            Text("Math")
                                .font(.system(size: 6, weight: .medium))
                                .foregroundStyle(.white.opacity(0.84))
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.leading, 9)
                        Spacer().frame(width: Self.notchHardwareWidth)
                        Text("25:00")
                            .font(.system(size: 6.5, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                            .padding(.trailing, 9)
                    }
                    .padding(.bottom, 1.5)
                }
                .frame(width: Self.notchSize.width, height: Self.notchSize.height)
                .opacity(isNotch ? 1 : 0)
                .scaleEffect(isNotch ? 1 : 0.92, anchor: .top)
            }
            .animation(.spring(duration: 0.34, bounce: 0.12), value: style)

            DemoCaption(text: isNotch
                ? t("刘海贴顶：顶部圆角向外融进屏幕边框，内容分列刘海两侧，进度沿刘海轮廓走。",
                    "Classic notch: The top corners curve outward into the bezel, content sits on both sides, and progress traces the notch outline.")
                : t("悬浮药丸：离顶边 6pt，与系统灵动岛同一行，进度沿药丸一圈走。",
                    "Floating pill: Sits 6pt below the top edge, aligned with the system islands, with progress tracing the pill outline."))
        }
    }
}

// MARK: - Screen-Edge Panel

private struct EdgeHUDDemo: View {
    let isEnglish: Bool
    let palette: PaletteConfig

    @State private var stripOut = false
    @State private var expanded = false
    @State private var pointerAtEdge = false
    @State private var breathe = false

    var body: some View {
        MiniScreen(height: 108) {
            ZStack(alignment: .bottomLeading) {
                Color.clear

                // 3pt strip: slides out from the edge, then breathes.
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [palette.glow.color, palette.accent.color],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(width: 3, height: 36)
                    .shadow(color: palette.glow.color.opacity(breathe ? 0.95 : 0.25), radius: breathe ? 6 : 1.5)
                    .opacity(breathe ? 1.0 : 0.45)
                    .offset(x: stripOut ? 0 : -8)
                    .opacity(expanded ? 0 : 1)
                    .padding(.bottom, 20)

                miniPanel
                    .scaleEffect(expanded ? 1 : 0.25, anchor: .bottomLeading)
                    .opacity(expanded ? 1 : 0)
                    .padding(.leading, 4)
                    .padding(.bottom, 8)

                MiniPointer()
                    .offset(x: pointerAtEdge ? 5 : 150, y: pointerAtEdge ? -30 : -52)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onAppear {
            withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) {
                breathe = true
            }
        }
        .task {
            do {
                // One loop is 5.16s, and something moves within the first 0.15s.
                while true {
                    try await demoPause(0.15)
                    withAnimation(.spring(duration: 0.32, bounce: 0.20)) { stripOut = true }
                    // Strip out and breathing: 0.75s in all, enough for the blue strip to register.
                    try await demoPause(0.75)
                    withAnimation(.easeInOut(duration: 0.40)) { pointerAtEdge = true }
                    // 0.40s glide to the edge, then a 0.22s hover beat.
                    try await demoPause(0.62)
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) { expanded = true }
                    // 0.28s slide out, then 1.35s to read the panel.
                    try await demoPause(1.63)
                    withAnimation(.easeInOut(duration: 0.40)) { pointerAtEdge = false }
                    // 0.40s glide away, then a 0.28s dwell.
                    try await demoPause(0.68)
                    withAnimation(.spring(response: 0.26, dampingFraction: 0.86)) { expanded = false }
                    // 0.26s tuck back, then 0.65s as a strip again.
                    try await demoPause(0.91)
                    withAnimation(.easeIn(duration: 0.22)) { stripOut = false }
                    // 0.22s hide, then a 0.20s reset.
                    try await demoPause(0.42)
                }
            } catch {
                // The popover closed.
            }
        }
    }

    private var miniPanel: some View {
        VStack(spacing: 5) {
            ZStack {
                Circle().stroke(Color.white.opacity(0.20), lineWidth: 2.5)
                Circle()
                    .trim(from: 0, to: 0.62)
                    .stroke(
                        LinearGradient(
                            colors: [palette.accent.color, palette.glow.color],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        style: StrokeStyle(lineWidth: 2.5, lineCap: .round)
                    )
                    .rotationEffect(.degrees(-90))
                Text("25:00")
                    .font(.system(size: 7, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.white)
            }
            .frame(width: 36, height: 36)

            HStack(spacing: 3) {
                ForEach(0..<4, id: \.self) { _ in
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(Color.white.opacity(0.16))
                        .frame(width: 14, height: 9)
                }
            }
        }
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(red: 0.03, green: 0.06, blue: 0.14).opacity(0.86))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(palette.accent.color.opacity(0.35), lineWidth: 0.8)
        )
        .shadow(color: .black.opacity(0.35), radius: 5, y: 2)
    }
}
