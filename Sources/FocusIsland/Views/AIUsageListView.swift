import SwiftUI
import FocusIslandCore

/// One platform per row, one bar per quota window, each with its own reset time.
/// Used as the whole dashboard when the timer module is off.
struct AIUsageListView: View {
    @ObservedObject var usageCoordinator: UsageCoordinator
    @ObservedObject var themeManager: ThemeManager
    var forceDark: Bool = false
    var onConnectPlatform: (AIPlatform) -> Void

    private var isDark: Bool { forceDark || themeManager.effectiveIsDark }
    @StateObject private var reorder = PlatformReorderState()
    private var primaryText: Color { isDark ? Color.white.opacity(0.94) : .primary }
    private var dimText: Color { isDark ? Color.white.opacity(0.58) : .secondary }
    private var lang: ResolvedLanguage { themeManager.resolvedLanguage }
    private func t(_ zh: String, _ english: String) -> String {
        L10n.t(zh, english, language: lang)
    }

    var body: some View {
        VStack(spacing: 0) {
            ForEach(themeManager.surfaces.enabledOrderedPlatforms) { platform in
                VStack(spacing: 0) {
                    row(usageCoordinator.snapshot(for: platform))
                        .padding(.vertical, 9)
                    Divider()
                        .overlay(isDark ? Color.white.opacity(0.10) : Color.black.opacity(0.08))
                        .opacity(platform == themeManager.surfaces.enabledOrderedPlatforms.last ? 0 : 1)
                }
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(
                            reorder.dragging == platform
                                ? (isDark ? Color(white: 0.08) : Color(nsColor: .windowBackgroundColor))
                                : Color.black.opacity(0.001)
                        )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(
                            reorder.dragging == platform
                                ? (isDark ? Color.white.opacity(0.16) : Color.black.opacity(0.10))
                                : Color.clear,
                            lineWidth: 0.75
                        )
                )
                .modifier(PlatformReorderModifier(platform: platform, state: reorder, themeManager: themeManager, space: "usageList"))
            }
        }
        .coordinateSpace(name: "usageList")
        .onPreferenceChange(PlatformFramesKey.self) { if reorder.frames != $0 { reorder.frames = $0 } }
    }

    private func color(for percent: Double, snapshot: AIUsageSnapshot) -> Color {
        let thresholds = themeManager.surfaces.thresholds(for: snapshot.platform)
        let level = snapshot.platform.alertLevel(forUsedPercent: percent, thresholds: thresholds)
        return themeManager.activePalette.usageListTextColor(for: level, isDark: isDark).color
    }

    @ViewBuilder
    private func row(_ snapshot: AIUsageSnapshot) -> some View {
        let palette = themeManager.activePalette
        let normalTint = palette.usageListTextColor(for: .normal, isDark: isDark).color
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                PlatformIconView(platform: snapshot.platform, size: 16, fallbackTint: normalTint)
                    .frame(width: 14)
                Text(snapshot.platform.fullName)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(primaryText)
                Spacer()
                if snapshot.state.isConnected, let note = snapshot.note {
                    // The card shows the short form; here there is room to say what it is.
                    Text(note.longText(language: themeManager.resolvedLanguage))
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(dimText)
                }
            }
            .lineLimit(1)

            switch snapshot.state {
            case .connected:
                let windows = [snapshot.primaryWindow, snapshot.secondaryWindow].compactMap { $0 }
                if windows.isEmpty {
                    Text(t("已连接，暂无配额数据", "Connected — no usage data yet"))
                        .font(.system(size: 10.5))
                        .foregroundStyle(dimText)
                        .padding(.leading, 20)
                }
                ForEach(Array(windows.enumerated()), id: \.offset) { _, window in
                    windowLine(window, snapshot: snapshot)
                }
            case .loading:
                Text(t("读取中…", "Loading…"))
                    .font(.system(size: 10.5))
                    .foregroundStyle(dimText)
                    .padding(.leading, 20)
            case .needsAuth(let reason):
                let tint = isDark ? palette.glow.color : palette.usageListActionColor(isError: false, isDark: false).color
                actionLine(text: reason.text(language: themeManager.resolvedLanguage), button: t("连接", "Connect"), tint: tint) {
                    onConnectPlatform(snapshot.platform)
                }
            case .error(let reason):
                // Retry fetches again; it must not open a sign-in window.
                let tint = isDark ? Color.orange : palette.usageListActionColor(isError: true, isDark: false).color
                actionLine(text: reason.text(language: themeManager.resolvedLanguage), button: t("重试", "Retry"), tint: tint) {
                    let platform = snapshot.platform
                    Task { await usageCoordinator.refresh(platform) }
                }
            }
        }
    }

    private func windowLine(_ window: UsageWindow, snapshot: AIUsageSnapshot) -> some View {
        // The color always follows the used percentage; only the number and the bar follow the mode.
        let tint = color(for: window.usedPercent, snapshot: snapshot)
        let mode = themeManager.surfaces.usageDisplayMode
        let fraction = window.displayedFraction(mode: mode)
        return HStack(spacing: 8) {
            Text(window.displayLabel(language: themeManager.resolvedLanguage))
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(dimText)
                .frame(width: 38, alignment: .leading)
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill((isDark ? Color.white : Color.black).opacity(0.12))
                    Capsule().fill(tint)
                        .frame(width: max(4, proxy.size.width * fraction))
                        .animation(.easeOut(duration: 0.3), value: fraction)
                }
            }
            .frame(height: 5)
            Text(window.formattedPercent(mode: mode, language: lang))
                .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(tint)
                .frame(width: 36, alignment: .trailing)
                .help(window.formattedPercent(mode: mode, language: lang, verbose: true))
            Text(UsageCoordinator.formatReset(window.resetsAt)?.resetsInText(language: themeManager.resolvedLanguage) ?? "")
                .font(.system(size: 10))
                .foregroundStyle(dimText)
                .frame(width: 86, alignment: .trailing)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .padding(.leading, 20)
    }

    private func actionLine(text: String, button: String, tint: Color, action: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            Text(text)
                .font(.system(size: 10.5))
                .foregroundStyle(dimText)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer()
            Button(action: action) {
                Text(button)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(tint)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(tint.opacity(isDark ? 0.18 : PaletteConfig.lightActionPillOpacity)))
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(.leading, 20)
    }
}
