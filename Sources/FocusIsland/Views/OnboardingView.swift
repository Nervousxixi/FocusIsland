import SwiftUI
import FocusIslandCore

/// First-run guide: pick which half of the app you want, then the three gestures that are not
/// discoverable by looking at the island. Reachable again from Settings.
struct OnboardingView: View {
    enum Choice: CaseIterable {
        case both
        case timerOnly
        case usageOnly

        func title(language: ResolvedLanguage) -> String {
            switch self {
            case .both: return L10n.t("学习计时 + AI 用量", "Study Timer + AI Usage", language: language)
            case .timerOnly: return L10n.t("只要学习计时", "Study Timer Only", language: language)
            case .usageOnly: return L10n.t("只要 AI 用量", "AI Usage Only", language: language)
            }
        }

        func detail(language: ResolvedLanguage) -> String {
            switch self {
            case .both:
                let count = AIPlatform.allCases.count
                return L10n.t(
                    "专注岛显示计时，展开后还能实时读取 \(count) 个平台的 AI 配额（Claude / Antigravity / Gemini）。",
                    "Dynamic Island shows your timer; expand it to track live AI quotas across \(count) platforms (Claude, Antigravity, Gemini).",
                    language: language
                )
            case .timerOnly:
                return L10n.t(
                    "番茄钟和正计时，完全离线，不联网也不读取任何 AI 凭据。",
                    "Pomodoro and Stopwatch timers only. Completely offline — no network requests or credential reads.",
                    language: language
                )
            case .usageOnly:
                return L10n.t(
                    "专注岛显示用量最高的 AI 平台，不显示计时器。",
                    "Dynamic Island shows your highest-usage AI platform, with no timer.",
                    language: language
                )
            }
        }

        var symbol: String {
            switch self {
            case .both: return "square.grid.2x2"
            case .timerOnly: return "timer"
            case .usageOnly: return "gauge.with.dots.needle.67percent"
            }
        }

        var showsTimer: Bool { self != .usageOnly }
        var showsUsage: Bool { self != .timerOnly }

        static func current(_ surfaces: SurfaceSettings) -> Choice {
            if !surfaces.showTimerModule { return .usageOnly }
            if !surfaces.showUsageModule { return .timerOnly }
            return .both
        }
    }

    @ObservedObject var themeManager: ThemeManager
    var onFinish: () -> Void

    @State private var page = 0
    @State private var choice: Choice?
    @State private var useIsland: Bool
    @State private var useMenuBar: Bool
    @State private var useEdgeHUD: Bool

    init(themeManager: ThemeManager, onFinish: @escaping () -> Void) {
        self.themeManager = themeManager
        self.onFinish = onFinish
        _choice = State(initialValue: themeManager.surfaces.hasCompletedOnboarding ? Choice.current(themeManager.surfaces) : nil)
        _useIsland = State(initialValue: themeManager.surfaces.showDynamicIsland)
        _useMenuBar = State(initialValue: themeManager.surfaces.showMenuBar)
        _useEdgeHUD = State(initialValue: themeManager.surfaces.showFloatingHUD)
    }

    private var lang: ResolvedLanguage { themeManager.resolvedLanguage }
    private var en: Bool { lang == .english }
    private func t(_ zh: String, _ english: String) -> String {
        L10n.t(zh, english, language: lang)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if page == 0 {
                choicePage
            } else if page == 1 {
                surfacesPage
            } else {
                gesturesPage
            }
        }
        .padding(24)
        .frame(width: 440, height: 400)
        .preferredColorScheme(themeManager.preferredColorScheme)
    }

    private var choicePage: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(t("你想用 FocusIsland 做什么？", "How do you want to use FocusIsland?"))
                .font(.system(size: 19, weight: .semibold))
            Text(t("支持学习计时与实时读取 AI 用量；只有选择含 AI 用量后才会开始读取。", "Supports study timers & live AI usage tracking; quotas are only read if you opt in."))
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            VStack(spacing: 8) {
                ForEach(Choice.allCases, id: \.self) { option in
                    let selected = (choice == option)
                    Button {
                        choice = option
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: option.symbol)
                                .font(.system(size: 18))
                                .frame(width: 28)
                                .foregroundStyle(selected ? Color.accentColor : .secondary)
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(option.title(language: lang))
                                        .font(.system(size: 13.5, weight: .semibold))
                                    if option == .both {
                                        Text(t("推荐", "Featured"))
                                            .font(.system(size: 9.5, weight: .semibold))
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 1.5)
                                            .background(Capsule().fill(Color.accentColor.opacity(0.18)))
                                            .foregroundStyle(Color.accentColor)
                                    }
                                }
                                Text(option.detail(language: lang))
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.secondary)
                                    .multilineTextAlignment(.leading)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer()
                            Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 16))
                                .foregroundStyle(selected ? Color.accentColor : Color.secondary.opacity(0.5))
                        }
                        .padding(11)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(selected ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.05))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(selected ? Color.accentColor.opacity(0.7) : Color.clear, lineWidth: 1)
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }

            Spacer(minLength: 0)

            HStack {
                Text(t("之后随时可以在「设置 › 通用与语言」里改。", "Change anytime in Settings › General."))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Spacer()
                Button(t("下一步", "Next")) {
                    guard let picked = choice else { return }
                    themeManager.surfaces = themeManager.surfaces.withModules(
                        timer: picked.showsTimer,
                        usage: picked.showsUsage
                    )
                    page = 1
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(choice == nil)
            }
        }
    }

    private func surfaceRow(_ title: String, _ detail: String, _ symbol: String, isOn: Binding<Bool>) -> some View {
        let selected = isOn.wrappedValue
        let isLast = selected && [useIsland, useMenuBar, useEdgeHUD].filter { $0 }.count == 1
        return Button {
            if !isLast { isOn.wrappedValue.toggle() }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .font(.system(size: 18))
                    .frame(width: 28)
                    .foregroundStyle(selected ? Color.accentColor : .secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 13.5, weight: .semibold))
                    Text(detail)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Image(systemName: selected ? "checkmark.square.fill" : "square")
                    .font(.system(size: 16))
                    .foregroundStyle(selected ? Color.accentColor : Color.secondary.opacity(0.5))
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(selected ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.05))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(selected ? Color.accentColor.opacity(0.7) : Color.clear, lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var surfacesPage: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(t("想从哪里使用？", "Where should FocusIsland appear?"))
                .font(.system(size: 19, weight: .semibold))
            Text(t("可以多选，至少保留一个。之后在「设置 › 通用与语言」里改。", "Choose at least one. You can change this anytime in Settings › General."))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)

            VStack(spacing: 8) {
                surfaceRow(
                    t("专注岛", "Dynamic Island"),
                    t("屏幕顶部摄像头旁的黑色药丸，点一下出小卡。", "A black pill around the camera at the top of your screen. Click it to open a compact card."),
                    "capsule.fill", isOn: $useIsland
                )
                surfaceRow(
                    t("菜单栏", "Menu Bar"),
                    t("右上角菜单栏里的图标，点一下打开面板。", "An icon in the top-right menu bar. Click it to open the dashboard."),
                    "menubar.rectangle", isOn: $useMenuBar
                )
                surfaceRow(
                    t("屏幕边缘浮窗", "Screen-Edge Panel"),
                    t("贴在屏幕边缘的呼吸蓝条，鼠标移过去展开。", "A gently pulsing blue strip on the screen edge. Hover over it to slide out the dashboard."),
                    "sidebar.right", isOn: $useEdgeHUD
                )
            }

            Spacer(minLength: 0)

            HStack {
                Button(t("上一步", "Back")) { page = 0 }
                Spacer()
                Button(t("下一步", "Next")) {
                    var surfaces = themeManager.surfaces
                    surfaces.showDynamicIsland = useIsland
                    surfaces.showMenuBar = useMenuBar
                    surfaces.showFloatingHUD = useEdgeHUD
                    themeManager.surfaces = surfaces
                    page = 2
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
    }

    private var steps: [(symbol: String, title: String, detail: String)] {
        var list: [(String, String, String)] = []
        let timerKey = themeManager.surfaces.hotkeyToggleTimer.displayString
        let islandKey = themeManager.surfaces.hotkeyToggleIsland.displayString
        if useIsland {
            list.append((
                "hand.tap",
                t("点一下专注岛", "Click Dynamic Island"),
                t("屏幕顶部摄像头两侧的黑色药丸就是它。点一下出小卡，再点小卡的 ⌄ 打开完整面板。",
                  "It’s the black pill around the camera at the top. Click once for the compact card, then click ⌄ for the full dashboard.")
            ))
        } else if useMenuBar {
            list.append((
                "menubar.rectangle",
                t("点菜单栏图标", "Click the menu bar icon"),
                t("右上角的 FocusIsland 图标，点一下打开面板。", "The FocusIsland icon at the top right opens the dashboard.")
            ))
        } else {
            list.append((
                "sidebar.right",
                t("把鼠标移到屏幕边缘", "Move the pointer to the screen edge"),
                t("贴边的蓝条会展开成面板，移开后自动收回。", "The blue strip expands into the dashboard and tucks away when you leave.")
            ))
        }
        if (choice?.showsTimer ?? false) && !themeManager.surfaces.enableGlobalHotkeys {
            // Global shortcuts are switched off in Settings: do not teach keys that do nothing.
            list.append((
                "play.fill",
                t("在面板里开始 / 暂停", "Start or pause from the dashboard"),
                useIsland
                    ? t("右键专注岛也能打开快捷菜单。全局快捷键已在「设置 › 通用与语言」关闭，可随时重新开启。",
                        "Right-click Dynamic Island for a quick menu too. Global shortcuts are off in Settings › General; turn them back on anytime.")
                    : t("全局快捷键已在「设置 › 通用与语言」关闭，可随时重新开启。",
                        "Global shortcuts are off in Settings › General; turn them back on anytime.")
            ))
        } else if choice?.showsTimer == true {
            let hotkeyDetail: String = useIsland
                ? t("在任何 app 里都有效；\(islandKey) 打开或收起专注岛。快捷键可在设置里改。",
                    "Works in any app. Press \(islandKey) to show or hide Dynamic Island. Customize both in Settings.")
                : t("在任何 app 里都有效，快捷键可在「设置 › 通用与语言」里修改。",
                    "Works in any app. You can change the shortcut in Settings › General.")
            list.append((
                "keyboard",
                "\(timerKey) " + t("开始 / 暂停", "start / pause"),
                hotkeyDetail
            ))
        } else if useIsland {
            list.append((
                "gauge.with.dots.needle.67percent",
                t("收起时看一眼", "Glance while collapsed"),
                t("药丸上显示的是当前用量最高的平台，快用完时会变黄、变红。",
                  "The pill shows your highest-usage platform and turns yellow, then red, as you approach the limit.")
            ))
        } else if useMenuBar {
            list.append((
                "gauge.with.dots.needle.67percent",
                t("随时查看各平台配额", "Check usage anytime"),
                t("点开菜单栏面板可查看所有平台的用量和重置倒计时，按住行可拖动排序；Claude 快到限额时图标会出现红/橙点。",
                  "Open the menu bar dashboard for every platform’s usage and reset countdown, and drag rows to reorder. A badge dot warns when Claude runs high.")
            ))
        } else {
            list.append((
                "gauge.with.dots.needle.67percent",
                t("边缘展开查看配额", "Check usage from the screen edge"),
                t("移到屏幕边缘展开面板即可查看所有平台配额与重置倒计时，按住行可拖动排序。",
                  "Hover over the screen edge to see every platform’s usage and reset countdown; drag rows to reorder.")
            ))
        }
        if useIsland {
            list.append((
                "arrow.up",
                t("Esc 或点别处", "Press Esc or click outside"),
                t("收起卡片。在卡片上双指上滑也可以。", "Collapses the card. A two-finger swipe up on the card works too.")
            ))
        }
        return list
    }

    private var gesturesTitle: String {
        switch steps.count {
        case 2: return t("两个操作就够了", "Two things to know")
        case 3: return t("三个操作就够了", "Three things to know")
        default: return t("快速上手", "Quick start")
        }
    }

    private var gesturesPage: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(gesturesTitle)
                .font(.system(size: 19, weight: .semibold))

            VStack(alignment: .leading, spacing: 14) {
                ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                    HStack(alignment: .top, spacing: 12) {
                        ZStack {
                            Circle().fill(Color.accentColor.opacity(0.15))
                            Text("\(index + 1)")
                                .font(.system(size: 13, weight: .bold, design: .rounded))
                                .foregroundStyle(Color.accentColor)
                        }
                        .frame(width: 28, height: 28)
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(step.title)
                                    .font(.system(size: 13.5, weight: .semibold))
                                Image(systemName: step.symbol)
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.secondary)
                            }
                            Text(step.detail)
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            .padding(.top, 4)

            if choice?.showsUsage == true {
                Text(t("AI 平台在「设置 › AI 用量」里连接；Claude 会自动读取本机 Claude Code 的登录。",
                       "Connect AI platforms in Settings › AI Usage. Claude automatically detects your local Claude Code sign-in."))
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 0)

            HStack {
                Button(t("上一步", "Back")) { page = 1 }
                Spacer()
                Button(t("开始使用", "Get Started")) {
                    themeManager.surfaces.hasCompletedOnboarding = true
                    onFinish()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
    }
}
