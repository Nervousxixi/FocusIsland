import SwiftUI
import FocusIslandCore

struct AIUsageGridView: View {
    @ObservedObject var usageCoordinator: UsageCoordinator
    @ObservedObject var themeManager: ThemeManager
    var forceDark: Bool = false
    var onConnectPlatform: (AIPlatform) -> Void

    private var isDark: Bool { forceDark || themeManager.effectiveIsDark }
    private var lang: ResolvedLanguage { themeManager.resolvedLanguage }
    private var en: Bool { lang == .english }
    private func t(_ zh: String, _ english: String) -> String {
        L10n.t(zh, english, language: lang)
    }
    @StateObject private var reorder = PlatformReorderState()

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                // Remaining mode says so, since the numbers alone read the same either way.
                Text(themeManager.surfaces.usageDisplayMode == .remaining
                     ? t("AI 配额监控 · 剩余", "AI Usage · Left")
                     : t("AI 配额监控", "AI Usage"))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(isDark ? Color.white.opacity(0.72) : Color.secondary)
                Spacer()
                if let updated = usageCoordinator.lastUpdatedAt {
                    // Ticks by itself: "just now" used to stay until something else redrew the view.
                    TimelineView(.periodic(from: .now, by: 15)) { context in
                        Text(UsageCoordinator.updatedAgoText(since: updated, now: context.date, language: lang))
                            .font(.system(size: 10))
                            .foregroundStyle(isDark ? Color.white.opacity(0.48) : Color.secondary.opacity(0.72))
                    }
                }
                Button {
                    Task { await usageCoordinator.refreshAll() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(isDark ? Color.white.opacity(0.72) : Color.secondary)
                        .rotationEffect(.degrees(usageCoordinator.isRefreshing ? 360 : 0))
                        .animation(
                            usageCoordinator.isRefreshing
                                ? .linear(duration: 0.9).repeatForever(autoreverses: false)
                                : .default,
                            value: usageCoordinator.isRefreshing
                        )
                }
                .buttonStyle(.plain)
                .help(t("立即刷新全部 \(themeManager.surfaces.enabledOrderedPlatforms.count) 个平台配额", "Refresh all AI usage"))
                .accessibilityLabel(t("刷新全部 AI 配额", "Refresh all AI usage"))
            }

            UsageCardGridLayout(columns: 2, spacing: 8) {
                ForEach(themeManager.surfaces.enabledOrderedPlatforms) { platform in
                    let thresholds = themeManager.surfaces.thresholds(for: platform)
                    AIUsageCard(
                        snapshot: usageCoordinator.snapshot(for: platform),
                        palette: themeManager.activePalette,
                        thresholds: thresholds,
                        displayMode: themeManager.surfaces.usageDisplayMode,
                        isDark: isDark,
                        language: lang,
                        onConnect: { onConnectPlatform(platform) },
                        onRetry: { Task { await usageCoordinator.refresh(platform) } }
                    )
                    .modifier(PlatformReorderModifier(platform: platform, state: reorder, themeManager: themeManager, space: "usageGrid"))
                }
            }
            .coordinateSpace(name: "usageGrid")
            .onPreferenceChange(PlatformFramesKey.self) { if reorder.frames != $0 { reorder.frames = $0 } }
        }
    }

}

private struct UsageCardGridLayout: Layout {
    var columns: Int = 2
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let totalWidth = proposal.width ?? 308
        let heights = rowHeights(containerWidth: totalWidth, subviews: subviews)
        guard !heights.isEmpty else { return CGSize(width: totalWidth, height: 0) }
        let totalHeight = heights.reduce(0, +) + spacing * CGFloat(max(0, heights.count - 1))
        return CGSize(width: totalWidth, height: totalHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let heights = rowHeights(containerWidth: bounds.width, subviews: subviews)
        let rects = UsageGridGeometry.slotFrames(
            count: subviews.count,
            containerWidth: bounds.width,
            rowHeights: heights,
            columns: columns,
            spacing: spacing
        )
        for (index, subview) in subviews.enumerated() where index < rects.count {
            let rect = rects[index]
            subview.place(
                at: CGPoint(x: bounds.minX + rect.minX, y: bounds.minY + rect.minY),
                anchor: .topLeading,
                proposal: ProposedViewSize(width: rect.width, height: rect.height)
            )
        }
    }

    private func rowHeights(containerWidth: CGFloat, subviews: Subviews) -> [CGFloat] {
        let count = subviews.count
        guard count > 0 else { return [] }
        let safeCols = max(1, columns)
        let width = max(0, containerWidth)
        let halfWidth = safeCols > 1
            ? max(0, (width - spacing * CGFloat(safeCols - 1)) / CGFloat(safeCols))
            : width

        var heights: [CGFloat] = []
        var index = 0
        while index < count {
            if UsageGridGeometry.isFullWidth(index: index, count: count, columns: safeCols) {
                let size = subviews[index].sizeThatFits(ProposedViewSize(width: width, height: nil))
                heights.append(size.height)
                index += 1
            } else {
                var rowMax: CGFloat = 0
                for _ in 0..<safeCols where index < count {
                    let size = subviews[index].sizeThatFits(ProposedViewSize(width: halfWidth, height: nil))
                    rowMax = max(rowMax, size.height)
                    index += 1
                }
                heights.append(rowMax)
            }
        }
        return heights
    }
}

/// Lays the quota tags out left to right and wraps to a new line instead of overflowing,
/// so a card never grows past the width its grid slot proposes.
private struct UsageTagFlowLayout: Layout {
    var spacing: CGFloat = 3
    var lineSpacing: CGFloat = 3

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        let lines = arrange(maxWidth: maxWidth, subviews: subviews)
        let width = lines.map(\.width).max() ?? 0
        let height = lines.map(\.height).reduce(0, +) + lineSpacing * CGFloat(max(0, lines.count - 1))
        return CGSize(width: min(width, maxWidth), height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for line in arrange(maxWidth: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for index in line.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(
                    at: CGPoint(x: x, y: y + (line.height - size.height) / 2),
                    anchor: .topLeading,
                    proposal: ProposedViewSize(size)
                )
                x += size.width + spacing
            }
            y += line.height + lineSpacing
        }
    }

    private struct Line { var indices: [Int] = []; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func arrange(maxWidth: CGFloat, subviews: Subviews) -> [Line] {
        var lines: [Line] = []
        var current = Line()
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let needed = current.indices.isEmpty ? size.width : current.width + spacing + size.width
            if !current.indices.isEmpty && needed > maxWidth {
                lines.append(current)
                current = Line(indices: [index], width: size.width, height: size.height)
            } else {
                current.indices.append(index)
                current.width = needed
                current.height = max(current.height, size.height)
            }
        }
        if !current.indices.isEmpty { lines.append(current) }
        return lines
    }
}

private struct AIUsageCard: View {
    let snapshot: AIUsageSnapshot
    let palette: PaletteConfig
    let thresholds: UsageAlertThresholds
    /// Used % or remaining %: numbers and bar only; colors still follow the used-based alert.
    let displayMode: UsageDisplayMode
    let isDark: Bool
    let language: ResolvedLanguage
    let onConnect: () -> Void
    /// An error is retried with a plain fetch; it must not open a sign-in window.
    let onRetry: () -> Void

    private var isEnglish: Bool { language == .english }
    private func t(_ zh: String, _ english: String) -> String {
        L10n.t(zh, english, language: language)
    }
    private var cardAlert: AlertLevel { snapshot.alertLevel(using: thresholds) }
    private var cardHeadline: Double { snapshot.headlinePercent(warningThreshold: thresholds.warningPercent) }

    var body: some View {
        let cardRadius: CGFloat = 12
        VStack(alignment: .leading, spacing: 6) {
            // The headline number never wraps ("100" over "%"). When the name and "⚠ 100%" do not
            // both fit, the triangle goes first (the red / orange number and border still say it),
            // and only then is the name truncated.
            ViewThatFits(in: .horizontal) {
                headerRow(showAlertIcon: true, fixedName: true)
                headerRow(showAlertIcon: false, fixedName: true)
                headerRow(showAlertIcon: false, fixedName: false)
            }

            switch snapshot.state {
            case .connected:
                let pct = displayMode.displayedFraction(forUsedPercent: cardHeadline)
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill((isDark ? Color.white : Color.black).opacity(0.10))
                        Capsule()
                            .fill(
                                LinearGradient(
                                    colors: [barColor, barGlowColor],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                            .frame(width: max(4, geo.size.width * pct))
                    }
                }
                .frame(height: 5)

                // One small tag per quota window: dim label, bright number.
                // Tags never widen the card: when even the dense row (e.g. AGY's
                // `7d 100%` + `重置 2d20h` + `C/G 0%`) doesn't fit, they wrap to a second line.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 4) { tagChips(dense: false) }
                    HStack(spacing: 3) { tagChips(dense: true) }
                    UsageTagFlowLayout(spacing: 3, lineSpacing: 3) { tagChips(dense: true) }
                }
                .lineLimit(1)

                // The last good numbers, kept through a rate limit / slow page / offline blip.
                if let issue = snapshot.refreshIssue {
                    HStack(spacing: 3) {
                        Image(systemName: "clock.arrow.circlepath")
                            .font(.system(size: 8, weight: .semibold))
                        Text(t("上次数据 ", "Last known ") + snapshot.updatedAt.formatted(date: .omitted, time: .shortened))
                            .font(.system(size: 9))
                            .monospacedDigit()
                    }
                    .foregroundStyle(Color.orange.opacity(0.85))
                    .lineLimit(1)
                    .help(issue.text(language: language))
                }

            case .loading:
                ProgressView()
                    .scaleEffect(0.55)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(t("读取中...", "Loading…"))
                    .font(.system(size: 9.5))
                    .foregroundStyle(isDark ? Color.white.opacity(0.52) : Color.secondary.opacity(0.72))

            case .needsAuth(let reason):
                Button(action: onConnect) {
                    Text(t("连接", "Connect"))
                        .font(.system(size: 10, weight: .semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2.5)
                        .background(Capsule().fill(palette.accent.color.opacity(0.26)))
                        .foregroundStyle(isDark ? palette.glow.color : palette.accent.color)
                }
                .buttonStyle(.plain)
                Text(reason.text(language: language))
                    .font(.system(size: 9))
                    .foregroundStyle(isDark ? Color.white.opacity(0.65) : .secondary)
                    .lineLimit(1)

            case .error(let reason):
                Button(action: onRetry) {
                    Text(t("重试", "Retry"))
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.orange)
                }
                .buttonStyle(.plain)
                Text(reason.text(language: language))
                    .font(.system(size: 9))
                    .foregroundStyle(isDark ? Color.white.opacity(0.65) : .secondary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        // Fills the height its grid slot proposes, so both cards in a row end on the same line
        // (e.g. AGY's tags wrapping to a second line no longer leave its neighbour shorter).
        .frame(maxWidth: .infinity, minHeight: 58, maxHeight: .infinity, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: cardRadius, style: .continuous)
                .fill((isDark ? Color.white : Color.black).opacity(isDark ? 0.08 : 0.04))
        )
        .overlay(
            RoundedRectangle(cornerRadius: cardRadius, style: .continuous)
                .strokeBorder(
                    cardAlert == .critical
                        ? Color.red.opacity(0.55)
                        : (cardAlert == .warning ? Color.orange.opacity(0.5) : (isDark ? Color.white.opacity(0.14) : Color.black.opacity(0.08))),
                    lineWidth: 0.75
                )
        )
    }

    private func headerRow(showAlertIcon: Bool, fixedName: Bool) -> some View {
        HStack(spacing: 4) {
            PlatformIconView(platform: snapshot.platform, size: 15, fallbackTint: barColor)
            Text(snapshot.platform.displayName)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(isDark ? Color.white.opacity(0.92) : .primary)
                .lineLimit(1)
                .fixedSize(horizontal: fixedName, vertical: false)
            Spacer(minLength: 2)
            if snapshot.state.isConnected {
                HStack(spacing: 2) {
                    if showAlertIcon && cardAlert != .normal {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 8.5))
                            .foregroundStyle(barColor)
                    }
                    Text(displayMode.formattedPercent(forUsedPercent: cardHeadline, language: language))
                        .font(.system(size: 11.5, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(barColor)
                }
                .fixedSize()
            }
        }
    }

    @ViewBuilder
    private func tagChips(dense: Bool) -> some View {
        ForEach(Array(tags.enumerated()), id: \.offset) { _, tag in
            HStack(spacing: dense ? 2 : 3) {
                Text(tag.label)
                    .foregroundStyle(isDark ? Color.white.opacity(0.5) : Color.secondary)
                Text(tag.value)
                    .fontWeight(.semibold)
                    .monospacedDigit()
                    .foregroundStyle(isDark ? Color.white.opacity(0.92) : .primary)
            }
            .font(.system(size: dense ? 8.6 : 9.5, weight: .medium, design: .rounded))
            .fixedSize()
            .padding(.horizontal, dense ? 3.5 : 5)
            .padding(.vertical, 2)
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill((isDark ? Color.white : Color.black).opacity(isDark ? 0.09 : 0.06))
            )
            .help(tag.help)
        }
    }

    private var barColor: Color {
        switch cardAlert {
        case .critical: return .red
        case .warning: return .orange
        case .normal: return palette.accent.color
        }
    }

    private var barGlowColor: Color {
        switch cardAlert {
        case .critical: return .pink
        case .warning: return .yellow
        case .normal: return palette.glow.color
        }
    }

    /// `help` is the hover text; empty for the 5h / 7d windows, which read fine as they are.
    private var tags: [(label: String, value: String, help: String)] {
        var list: [(label: String, value: String, help: String)] = []
        if let p = snapshot.primaryWindow {
            list.append((p.displayLabel(language: language), p.formattedPercent(mode: displayMode, language: language), ""))
        }
        if let s = snapshot.secondaryWindow {
            list.append((s.displayLabel(language: language), s.formattedPercent(mode: displayMode, language: language), ""))
        } else if let reset = UsageCoordinator.formatReset(snapshot.primaryWindow?.resetsAt) {
            list.append((
                ResetCountdown.tagLabel(language: language),
                reset.compactText(language: language),
                ResetCountdown.tagHelpText(language: language)
            ))
        }
        if let note = snapshot.note {
            let tag = note.tag(language: language)
            list.append((tag.label, tag.value, note.helpText(language: language)))
        }
        return list
    }
}
