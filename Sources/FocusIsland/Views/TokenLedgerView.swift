import SwiftUI
import AppKit
import Charts
import FocusIslandCore

// MARK: - Token Ledger

/// Settings › Token Ledger: a dashboard (dark, or light by the app's appearance / its own switch) of what the local Claude Code, Codex and Antigravity
/// logs say was spent, priced at public API rates. Layout ideas from the open-source Token Monitor
/// (MIT): a full-precision total that counts up, the token mix bar, live speed, a 3D activity
/// skyline / 2D heatmap, a stats strip, per-model bars and subscription value multiples.
struct TokenLedgerPage: View, SettingsPageSupport {
    @ObservedObject var themeManager: ThemeManager
    @ObservedObject var store: TokenLedgerStore

    @State private var range: TokenLedgerRange = .today
    @State private var activityStyle: ActivityStyle = .skyline
    @State private var activityMetric: Metric = .tokens
    @State private var trendMetric: Metric = .tokens
    /// Models whose detail is open; opening one leaves the others open.
    @State private var expandedModels: Set<String> = []
    @State private var showPrices = false
    @State private var showAllModels = false
    /// Drives the count-up of the big numbers and the growth of bars and the skyline.
    @State private var shownTotal: Double = 0
    @State private var shownCost: Double = 0
    @State private var reveal: Double = 0
    @State private var hoveredDay: String?
    /// Whether the Settings window is on screen. It is closed by ordering out, not released, so
    /// this page (and its `.task`) stays alive after the window is closed.
    @State private var windowVisible = true

    enum ActivityStyle: String { case skyline, heatmap }
    enum Metric: String { case tokens, cost }

    private var calendar: Calendar { .current }
    /// Month names in the app's language (was the macOS locale: "December 2026" in a Chinese UI).
    private var appLocale: Locale { Locale(identifier: StudyFormatting.localeIdentifier(for: themeManager.resolvedLanguage)) }

    var body: some View {
        let now = Date()
        let summary = store.summary(range: range, now: now, calendar: calendar)

        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                header
                if store.records.isEmpty {
                    emptyCard
                } else {
                    heroCard(summary)
                    velocityCard(store.velocity(now: now))
                    activityCard(now: now)
                    statsGrid(summary)
                    if !summary.isEmpty {
                        modelsCard(summary)
                    }
                    if summary.days.count > 1, !summary.isEmpty {
                        trendCard(summary)
                    }
                    subscriptionsCard(now: now)
                    pricesCard
                }
                footer
            }
            // A wider right margin: the scroll bar runs down the right edge, and the cards' own
            // controls (Token / Cost, 3D / 2D) sat right against it.
            .padding(.vertical, 16)
            .padding(.leading, 20)
            .padding(.trailing, 28)
        }
        .background(background)
        .environment(\.colorScheme, isDark ? .dark : .light)
        .onAppear {
            store.refreshIfStale()
            animateNumbers(summary)
        }
        .onChange(of: range) { _, _ in
            shownTotal = 0
            shownCost = 0
            reveal = 0
        }
        .onChange(of: summary.totals.total) { _, _ in animateNumbers(summary) }
        .onChange(of: summary.costUSD) { _, _ in animateNumbers(summary) }
        .background(LedgerWindowVisibilityReader(isVisible: $windowVisible))
        .task(id: windowVisible) {
            // Live while the page is on screen: re-read the logs (only changed files are parsed).
            // Closing, minimising or fully covering the Settings window pauses this; the Settings
            // window is reused, so without that the loop kept rescanning every 20 s after it closed.
            guard windowVisible else { return }
            store.refreshIfStale(maxAge: 20)
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 20 * 1_000_000_000)
                if Task.isCancelled { break }
                store.refresh()
            }
        }
    }

    /// Sentences with numbers in them: L10nCatalog looks up fixed English text, so these carry the
    /// Japanese / French / Spanish / Korean text here (they fell back to English before).
    private func t(_ zh: String, _ english: String, ja: String, fr: String, es: String, ko: String) -> String {
        L10nCatalog.Translations(ja: ja, fr: fr, es: es, ko: ko).text(for: themeManager.resolvedLanguage) ?? t(zh, english)
    }

    private func animateNumbers(_ summary: TokenLedgerSummary) {
        withAnimation(.easeOut(duration: shownTotal == 0 ? 1.3 : 0.6)) {
            shownTotal = Double(summary.totals.total)
            shownCost = summary.costUSD
        }
        withAnimation(.spring(response: 0.9, dampingFraction: 0.8)) {
            reveal = 1
        }
    }

    // MARK: - Chrome

    /// Dark by default when the app is dark; the header's switch can pin it light or dark.
    private var isDark: Bool {
        store.settings.appearance.isDark(appIsDark: themeManager.effectiveIsDark)
    }
    /// Text and hairlines: white on the dark page, black on the light one.
    private var ink: Color { isDark ? .white : .black }
    /// "Earned its fee" green, readable on either page.
    private var goodGreen: Color { isDark ? Color(red: 0.45, green: 0.92, blue: 0.70) : Color(red: 0.05, green: 0.58, blue: 0.38) }

    private var background: some View {
        ZStack {
            LinearGradient(
                colors: isDark
                    ? [Color(red: 0.03, green: 0.04, blue: 0.08), Color(red: 0.025, green: 0.03, blue: 0.05)]
                    : [Color(red: 0.965, green: 0.97, blue: 0.985), Color(red: 0.935, green: 0.945, blue: 0.965)],
                startPoint: .top,
                endPoint: .bottom
            )
            RadialGradient(colors: [palette.glow.color.opacity(isDark ? 0.22 : 0.14), .clear], center: .topLeading, startRadius: 0, endRadius: 460)
            RadialGradient(colors: [palette.accent.color.opacity(isDark ? 0.10 : 0.07), .clear], center: .topTrailing, startRadius: 0, endRadius: 380)
        }
        .ignoresSafeArea()
    }

    /// Light / dark / follow the app, for this page only.
    private var appearanceMenu: some View {
        Menu {
            Picker(selection: $store.settings.appearance) {
                ForEach(LedgerAppearance.allCases, id: \.self) { appearance in
                    Text(appearance.displayName(language: themeManager.resolvedLanguage)).tag(appearance)
                }
            } label: {
                EmptyView()
            }
            .pickerStyle(.inline)
        } label: {
            Image(systemName: isDark ? "moon.fill" : "sun.max.fill")
                .font(.system(size: 11, weight: .semibold))
                .frame(width: 24, height: 24)
                .background(Circle().fill(ink.opacity(0.08)))
                .contentShape(Circle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(t("外观：浅色 / 深色 / 跟随外观", "Appearance: light, dark or match the app"))
    }

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(isDark ? Color.white.opacity(0.045) : Color.white.opacity(0.86))
                .shadow(color: .black.opacity(isDark ? 0 : 0.05), radius: 6, y: 2)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(ink.opacity(isDark ? 0.08 : 0.07), lineWidth: 0.8)
        )
    }

    private func label(_ text: String) -> some View {
        Text(en ? text.uppercased() : text)
            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
            .tracking(en ? 0.8 : 0.2)
            .foregroundStyle(ink.opacity(0.55))
    }

    /// `compact` (1, 2) trims the padding and type so the range tabs still fit a narrow settings window.
    private func toggle<T: Hashable>(_ selection: Binding<T>, _ options: [(T, String)], compact: Int = 0) -> some View {
        HStack(spacing: compact > 0 ? 0 : 2) {
            ForEach(options, id: \.0) { option in
                let selected = selection.wrappedValue == option.0
                Button {
                    withAnimation(.easeOut(duration: 0.18)) { selection.wrappedValue = option.0 }
                } label: {
                    Text(option.1)
                        .font(.system(size: [10.5, 10, 9.5][min(compact, 2)], weight: .semibold))
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.horizontal, [8, 5.5, 4][min(compact, 2)])
                        .padding(.vertical, 3)
                        .foregroundStyle(selected ? ink : ink.opacity(0.55))
                        .background(
                            Capsule()
                                .fill(selected ? (isDark ? ink.opacity(0.16) : Color.white) : .clear)
                                .shadow(color: .black.opacity(selected && !isDark ? 0.08 : 0), radius: 1.5, y: 0.5)
                        )
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(Capsule().fill(ink.opacity(0.06)))
    }

    private var header: some View {
        let ranges = TokenLedgerRange.allCases.map { ($0, $0.displayName(language: themeManager.resolvedLanguage)) }
        return HStack(spacing: 8) {
            // All seven ranges visible: normal tabs, then tighter ones; scroll only as a last resort
            // (a cut-off "This Month" hid "All" at the 640pt minimum window width).
            ViewThatFits(in: .horizontal) {
                toggle($range, ranges)
                toggle($range, ranges, compact: 1)
                toggle($range, ranges, compact: 2)
                ScrollView(.horizontal, showsIndicators: false) {
                    toggle($range, ranges, compact: 2)
                }
            }
            Spacer(minLength: 0)
            appearanceMenu
            Button {
                store.refresh()
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 11, weight: .semibold))
                    .rotationEffect(.degrees(store.isScanning ? 360 : 0))
                    .animation(store.isScanning ? .linear(duration: 0.9).repeatForever(autoreverses: false) : .default, value: store.isScanning)
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(ink.opacity(0.08)))
            }
            .buttonStyle(.plain)
            .help(t("重新扫描", "Rescan"))
        }
    }

    private var emptyCard: some View {
        card {
            if store.isScanning || store.lastScan == nil {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(t("正在读取本机记录…", "Reading local logs…"))
                        .foregroundStyle(.secondary)
                }
            } else {
                Text(t("还没有找到 token 记录", "No token records found yet"))
                    .font(.system(size: 14, weight: .semibold))
                footnote(t(
                    "用过 Claude Code、Codex 或 Antigravity 之后，这里会自动出现用量。",
                    "Usage shows up here automatically once you have used Claude Code, Codex or Antigravity."
                ))
            }
        }
    }

    // MARK: - Hero

    private func heroCard(_ summary: TokenLedgerSummary) -> some View {
        card {
            HStack(alignment: .top) {
                label(t("总 Token", "Total Tokens"))
                Spacer()
                if let hit = summary.totals.cacheHitRate {
                    HStack(spacing: 3) {
                        Image(systemName: "bolt.fill").font(.system(size: 9))
                        Text(t("缓存命中 ", "Cache hit ") + "\(Int((hit * 100).rounded()))%")
                    }
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(palette.accent.color)
                    .help(t("提示词中从缓存读取的比例；越高越省钱。", "Share of prompt tokens read from the cache; higher is cheaper."))
                }
            }

            HStack(alignment: .center, spacing: 10) {
                CountingText(value: shownTotal) { TokenLedgerFormatting.grouped(Int($0.rounded())) }
                    .font(.system(size: summary.totals.total >= 1_000_000_000_000 ? 38 : 44, weight: .regular))
                    .monospacedDigit()
                    .tracking(-0.5)
                    .foregroundStyle(
                        LinearGradient(colors: [ink, ink.opacity(isDark ? 0.78 : 0.82)], startPoint: .top, endPoint: .bottom)
                    )
                    .lineLimit(1)
                    .fixedSize()
                if summary.totals.total >= 10_000 {
                    Text("≈ " + TokenLedgerFormatting.tokens(summary.totals.total))
                        .font(.system(size: 12, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(ink.opacity(0.7))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(ink.opacity(0.08)))
                        .overlay(Capsule().strokeBorder(ink.opacity(0.1), lineWidth: 0.6))
                }
                Spacer(minLength: 0)
            }

            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 1) {
                    CountingText(value: shownCost) { TokenLedgerFormatting.usd($0) }
                        .font(.system(size: 17, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(
                            LinearGradient(colors: [palette.accent.color, palette.glow.color], startPoint: .leading, endPoint: .trailing)
                        )
                    Text(t("API 等值", "API equivalent"))
                        .font(.system(size: 10.5))
                        .foregroundStyle(ink.opacity(0.45))
                }
                Spacer()
                heroStat(TokenLedgerFormatting.grouped(summary.requests), t("请求", "Requests"), symbol: "bubble.left.and.bubble.right")
                heroStat(TokenLedgerFormatting.duration(summary.activeSeconds), t("活跃时长", "Active time"), symbol: "clock")
            }

            mixBar(summary.totals)

            if summary.unpricedTokens > 0 {
                let n = TokenLedgerFormatting.tokens(summary.unpricedTokens)
                footnote(t(
                    "另有 \(n) token 来自未定价的模型，没有计入金额。",
                    "\(n) more tokens came from unpriced models and are not in the total.",
                    ja: "ほかに \(n) トークンが単価未設定のモデルのもので、金額には含まれていません。",
                    fr: "\(n) tokens de plus viennent de modèles sans tarif et ne sont pas comptés.",
                    es: "Otros \(n) tokens vienen de modelos sin precio y no se incluyen en el total.",
                    ko: "가격이 없는 모델의 토큰 \(n)개는 금액에 포함되지 않았습니다."
                ))
            }
        }
    }

    private func heroStat(_ value: String, _ caption: String, symbol: String) -> some View {
        VStack(alignment: .trailing, spacing: 1) {
            Text(value)
                .font(.system(size: 15, weight: .semibold, design: .rounded))
                .monospacedDigit()
            HStack(spacing: 3) {
                Image(systemName: symbol).font(.system(size: 9))
                Text(caption)
            }
            .font(.system(size: 10.5))
            .foregroundStyle(ink.opacity(0.45))
        }
        .padding(.leading, 12)
    }

    private var mixColors: [Color] {
        [
            Color(red: 0.91, green: 0.50, blue: 0.40),
            Color(red: 0.30, green: 0.75, blue: 0.72),
            Color(red: 0.36, green: 0.55, blue: 0.98),
            isDark ? Color(red: 0.95, green: 0.95, blue: 0.97) : Color(red: 0.42, green: 0.44, blue: 0.5),
        ]
    }

    private func mixBar(_ totals: TokenCounts) -> some View {
        let parts: [(String, Int, Color)] = [
            (t("输入", "Input"), totals.input, mixColors[0]),
            (t("缓存读取", "Cache read"), totals.cacheRead, mixColors[1]),
            (t("缓存写入", "Cache write"), totals.cacheWrite, mixColors[2]),
            (t("输出", "Output"), totals.output, mixColors[3]),
        ].filter { $0.1 > 0 }
        let total = max(1, totals.total)
        return VStack(alignment: .leading, spacing: 7) {
            GeometryReader { proxy in
                let gap: CGFloat = 2
                let usable = max(0, proxy.size.width - gap * CGFloat(max(0, parts.count - 1)))
                HStack(spacing: gap) {
                    ForEach(parts, id: \.0) { part in
                        Capsule()
                            .fill(part.2)
                            .frame(width: max(3, usable * CGFloat(part.1) / CGFloat(total) * reveal))
                    }
                    Spacer(minLength: 0)
                }
            }
            .frame(height: 8)

            // Wraps to a second line rather than cutting labels to "Cache r…" in a narrow window.
            LedgerFlowLayout(spacing: 10, lineSpacing: 4) {
                ForEach(parts, id: \.0) { part in
                    HStack(spacing: 4) {
                        RoundedRectangle(cornerRadius: 1.5).fill(part.2).frame(width: 7, height: 7)
                        Text(part.0).foregroundStyle(ink.opacity(0.55))
                        Text(TokenLedgerFormatting.tokens(part.1)).foregroundStyle(ink.opacity(0.9))
                    }
                    .font(.system(size: 10.5, weight: .medium))
                    .monospacedDigit()
                    .lineLimit(1)
                    .fixedSize()
                }
            }
        }
    }

    // MARK: - Live speed

    private func velocityCard(_ velocity: TokenVelocity) -> some View {
        card {
            HStack {
                label(t("实时速度", "Live Velocity"))
                Spacer()
                HStack(spacing: 4) {
                    Circle()
                        .fill(velocity.isActive ? Color.green : ink.opacity(0.3))
                        .frame(width: 6, height: 6)
                        .shadow(color: velocity.isActive ? .green : .clear, radius: 3)
                    Text(velocity.isActive
                         ? t("\(velocity.models.count) 个模型在跑", velocity.models.count == 1 ? "1 active" : "\(velocity.models.count) active",
                             ja: "\(velocity.models.count) モデル稼働中",
                             fr: velocity.models.count == 1 ? "1 actif" : "\(velocity.models.count) actifs",
                             es: velocity.models.count == 1 ? "1 activo" : "\(velocity.models.count) activos",
                             ko: "\(velocity.models.count)개 모델 실행 중")
                         : t("闲置", "Idle"))
                }
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(ink.opacity(0.6))
            }
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 1) {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(TokenLedgerFormatting.tokens(Int(velocity.tokensPerSecond.rounded())))
                            .font(.system(size: 30, weight: .light, design: .rounded))
                            .monospacedDigit()
                            .contentTransition(.numericText())
                        Text("tok/s")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(ink.opacity(0.5))
                    }
                    Text("≈ " + TokenLedgerFormatting.tokens(Int((velocity.tokensPerSecond * 60).rounded())) + " TPM · " + t("最近 5 分钟", "last 5 min"))
                        .font(.system(size: 10.5))
                        .foregroundStyle(ink.opacity(0.45))
                }
                Sparkline(values: velocity.perMinute.map(Double.init), color: palette.accent.color, glow: palette.glow.color)
                    .frame(height: 46)
                    .frame(maxWidth: .infinity)
            }
            ForEach(velocity.models.prefix(3)) { rate in
                HStack(spacing: 6) {
                    Circle().fill(Color(hex: rate.source.colorHex)).frame(width: 6, height: 6)
                    Text(rate.model)
                        .font(.system(size: 11, design: .monospaced))
                        .lineLimit(1)
                    Text(rate.source.displayName)
                        .font(.system(size: 10.5))
                        .foregroundStyle(ink.opacity(0.4))
                    Spacer()
                    Text(TokenLedgerFormatting.tokens(Int(rate.tokensPerSecond.rounded())) + " tok/s")
                        .font(.system(size: 11, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(ink.opacity(0.8))
                }
            }
        }
    }

    // MARK: - Activity

    private func activityCard(now: Date) -> some View {
        let daily = store.dailyTotals(now: now)
        let grid = ActivityGrid(daily: daily, now: now, calendar: calendar, weeks: 26, metric: activityMetric == .cost ? .cost : .tokens, locale: appLocale)
        let peakText: String? = (hoveredDay ?? grid.peakDay).map { day in
            let value = daily[day]
            return (hoveredDay == nil ? t("单日最高 ", "Peak ") : "") + shortDay(day) + " · "
                + TokenLedgerFormatting.tokens(value?.tokens ?? 0) + " · " + TokenLedgerFormatting.usd(value?.costUSD ?? 0)
        }
        let toggles = HStack(spacing: 6) {
            toggle($activityMetric, [(.tokens, "Token"), (.cost, t("成本", "Cost"))])
            toggle($activityStyle, [(.skyline, "3D"), (.heatmap, "2D")])
        }
        return card {
            // One line when it fits; in a narrow window the peak day moves under the title
            // instead of being cut to "19.4M · $1…" (and the title no longer wraps).
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) {
                    label(t("Token 活动", "Token Activity")).fixedSize()
                    if let peakText { activityPeak(peakText).fixedSize() }
                    Spacer(minLength: 4)
                    toggles
                }
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        label(t("Token 活动", "Token Activity")).fixedSize()
                        Spacer(minLength: 4)
                        toggles
                    }
                    if let peakText { activityPeak(peakText) }
                }
            }
            Group {
                switch activityStyle {
                case .skyline:
                    SkylineView(
                        grid: grid,
                        progress: reveal,
                        accent: palette.accent.color,
                        glow: palette.glow.color,
                        valueText: { cell in
                            shortDay(cell.day) + " · " + (activityMetric == .cost
                                ? TokenLedgerFormatting.usd(cell.value)
                                : TokenLedgerFormatting.tokens(Int(cell.value)))
                        },
                        resetHelp: t("回到默认视角（或双击图表）", "Reset view (or double-click the chart)"),
                        hoveredDay: $hoveredDay
                    )
                    .frame(height: 230)
                case .heatmap:
                    HeatmapView(grid: grid, accent: palette.accent.color, glow: palette.glow.color, hoveredDay: $hoveredDay)
                        .aspectRatio(3.45, contentMode: .fit)
                }
            }
            .frame(maxWidth: .infinity)
            Text(activityStyle == .skyline
                 ? t("最近 26 周 · 每根一天 · 拖曳旋转，双指缩放，双击回正", "Last 26 weeks · one tower per day · drag to turn, pinch to zoom, double-click to reset")
                 : t("最近 26 周 · 每一格是一天", "Last 26 weeks · one cell per day"))
                .font(.system(size: 10))
                .foregroundStyle(ink.opacity(0.35))
        }
    }

    private func activityPeak(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10.5, weight: .medium))
            .monospacedDigit()
            .foregroundStyle(ink.opacity(0.6))
            .lineLimit(1)
    }

    private func shortDay(_ key: String) -> String {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return key }
        return "\(parts[1])/\(parts[2])"
    }

    // MARK: - Stats strip

    private func statsGrid(_ summary: TokenLedgerSummary) -> some View {
        let items: [(String, String)] = [
            (TokenLedgerFormatting.tokens(summary.totals.total), t("总 Token", "Total tokens")),
            (TokenLedgerFormatting.usd(summary.costUSD), t("API 等值", "Total cost")),
            ("\(summary.activeDays)", t("活跃天数", "Active days")),
            ("\(summary.streakDays)", t("连续天数", "Current streak")),
            (TokenLedgerFormatting.duration(summary.activeSeconds), t("活跃时长", "Active time")),
            (summary.days.map(\.tokens).max().map { $0 > 0 ? TokenLedgerFormatting.tokens($0) : "—" } ?? "—", t("单日最高", "Peak day")),
            (summary.topModel.map(Self.tileModelName) ?? "—", t("最常用模型", "Top model")),
            (TokenLedgerFormatting.tokens(summary.requests), t("请求数", "Requests")),
        ]
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
            ForEach(items, id: \.1) { item in
                VStack(spacing: 3) {
                    Text(item.0)
                        .font(.system(size: 15, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .truncationMode(.middle)
                    Text(item.1)
                        .font(.system(size: 10))
                        .foregroundStyle(ink.opacity(0.45))
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .padding(.horizontal, 4)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(isDark ? Color.white.opacity(0.045) : Color.white.opacity(0.86)))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(ink.opacity(0.07), lineWidth: 0.8))
            }
        }
    }

    /// The stats tile is ~100pt wide: `claude-opus-4-5-20251101` shows as `claude-opus-4-5`
    /// (the full id is in the Models card below).
    static func tileModelName(_ model: String) -> String {
        let parts = model.split(separator: "-")
        if let last = parts.last, last.count == 8, last.allSatisfy(\.isNumber), parts.count > 1 {
            return parts.dropLast().joined(separator: "-")
        }
        return model
    }

    // MARK: - Models

    private func modelsCard(_ summary: TokenLedgerSummary) -> some View {
        let maxTokens = max(1, summary.byModel.map(\.counts.total).max() ?? 1)
        let all = summary.byModel.sorted { $0.counts.total > $1.counts.total }
        let rows = showAllModels ? all : Array(all.prefix(6))
        return card {
            HStack {
                label(t("模型", "Models"))
                Spacer()
                Text(t("点一下看明细", "Click for details"))
                    .font(.system(size: 10))
                    .foregroundStyle(ink.opacity(0.35))
            }
            ForEach(rows) { row in
                modelRow(row, maxTokens: maxTokens)
                if row.id != rows.last?.id {
                    Divider().overlay(ink.opacity(0.06))
                }
            }
            if all.count > 6 {
                Button {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { showAllModels.toggle() }
                } label: {
                    HStack(spacing: 4) {
                        Text(showAllModels ? t("收起", "Show less") : t("显示全部 \(all.count) 个模型", "Show all \(all.count) models",
                                                                                       ja: "全 \(all.count) モデルを表示", fr: "Afficher les \(all.count) modèles",
                                                                                       es: "Mostrar los \(all.count) modelos", ko: "모델 \(all.count)개 모두 보기"))
                        Image(systemName: showAllModels ? "chevron.up" : "chevron.down")
                            .font(.system(size: 9, weight: .semibold))
                    }
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(ink.opacity(0.6))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(ink.opacity(0.05)))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func modelRow(_ row: TokenLedgerSummary.ModelRow, maxTokens: Int) -> some View {
        let expanded = expandedModels.contains(row.id)
        let color = Color(hex: row.source.colorHex)
        return VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                    if expanded {
                        expandedModels.remove(row.id)
                    } else {
                        expandedModels.insert(row.id)
                    }
                }
            } label: {
                HStack(alignment: .top, spacing: 8) {
                    PlatformIconView(platform: row.source.platform, size: 14, fallbackTint: color)
                        .padding(.top, 1)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(row.model)
                            .font(.system(size: 12, weight: .medium, design: .monospaced))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Text(row.source.displayName)
                            .font(.system(size: 10))
                            .foregroundStyle(ink.opacity(0.4))
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 1) {
                        Text(TokenLedgerFormatting.grouped(row.counts.total))
                            .font(.system(size: 12.5, weight: .medium, design: .rounded))
                            .monospacedDigit()
                        if let cost = row.costUSD {
                            Text(TokenLedgerFormatting.usd(cost))
                                .font(.system(size: 10.5))
                                .monospacedDigit()
                                .foregroundStyle(ink.opacity(0.5))
                        } else {
                            unpricedBadge
                        }
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(ink.opacity(0.06))
                    Capsule()
                        .fill(LinearGradient(colors: [color.opacity(0.75), color], startPoint: .leading, endPoint: .trailing))
                        .frame(width: max(4, proxy.size.width * CGFloat(row.counts.total) / CGFloat(maxTokens) * reveal))
                        .shadow(color: color.opacity(0.5), radius: 3)
                }
            }
            .frame(height: 4)

            if expanded {
                VStack(spacing: 3) {
                    let prompt = row.counts.input + row.counts.cacheRead + row.counts.cacheWrite
                    let hit = prompt > 0 ? Int((Double(row.counts.cacheRead) / Double(prompt) * 100).rounded()) : 0
                    detailLine(t("输入（缓存命中）", "Input (cache hit)") + " \(hit)%", row.counts.cacheRead)
                    detailLine(t("输入（未命中）", "Input (cache miss)"), row.counts.input)
                    detailLine(t("缓存写入", "Cache write"), row.counts.cacheWrite)
                    detailLine(t("输出", "Output"), row.counts.output)
                    detailLine(t("请求", "Requests"), row.requests)
                }
                .padding(.leading, 22)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(.vertical, 2)
    }

    private func detailLine(_ title: String, _ value: Int) -> some View {
        HStack {
            Text(title).foregroundStyle(ink.opacity(0.5))
            Spacer()
            Text(TokenLedgerFormatting.grouped(value)).monospacedDigit().foregroundStyle(ink.opacity(0.8))
        }
        .font(.system(size: 10.5, design: .monospaced))
    }

    private var unpricedBadge: some View {
        Text(t("未定价", "Unpriced"))
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.orange)
            .padding(.horizontal, 6)
            .padding(.vertical, 1.5)
            .background(Capsule().fill(Color.orange.opacity(0.16)))
    }

    // MARK: - Trend

    private struct TrendPoint: Identifiable {
        let date: Date
        let source: TokenSource
        let value: Double
        var id: String { "\(date.timeIntervalSince1970)-\(source.rawValue)" }
    }

    private func trendCard(_ summary: TokenLedgerSummary) -> some View {
        let points: [TrendPoint] = summary.days.flatMap { day in
            TokenSource.allCases.compactMap { source -> TrendPoint? in
                let value = trendMetric == .cost ? day.costBySource[source] ?? 0 : Double(day.tokensBySource[source] ?? 0)
                return value > 0 ? TrendPoint(date: day.date, source: source, value: value * reveal) : nil
            }
        }
        let sources = summary.bySource.map(\.source)
        let totalValue = trendMetric == .cost ? summary.costUSD : Double(summary.totals.total)
        return card {
            HStack {
                label(t("每日趋势", "Daily Trend"))
                Spacer()
                toggle($trendMetric, [(.tokens, "Token"), (.cost, t("成本", "Cost"))])
            }
            Chart(points) { point in
                BarMark(
                    x: .value("Day", point.date, unit: .day),
                    y: .value("Value", point.value)
                )
                .foregroundStyle(by: .value("Source", point.source.displayName))
                .cornerRadius(2.5)
            }
            .chartForegroundStyleScale(domain: sources.map(\.displayName), range: sources.map { Color(hex: $0.colorHex) })
            .chartLegend(.hidden)
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                    AxisGridLine().foregroundStyle(ink.opacity(0.07))
                    AxisValueLabel {
                        if let v = value.as(Double.self) {
                            Text(trendMetric == .cost ? TokenLedgerFormatting.usd(v) : TokenLedgerFormatting.tokens(Int(v)))
                                .font(.system(size: 9.5))
                                .foregroundStyle(ink.opacity(0.45))
                        }
                    }
                }
            }
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 6)) { _ in
                    AxisValueLabel(format: .dateTime.month(.defaultDigits).day())
                        .foregroundStyle(ink.opacity(0.45))
                }
            }
            // Room past the last bar so a date tick near the right edge keeps its whole label
            // (the "All" range otherwise showed "1…" for 12/1).
            .chartXScale(range: .plotDimension(endPadding: 14))
            .frame(height: 150)

            // Legend with each source's share, as in Token Monitor.
            LedgerFlowLayout(spacing: 12, lineSpacing: 4) {
                ForEach(summary.bySource) { row in
                    let value = trendMetric == .cost ? row.costUSD : Double(row.counts.total)
                    HStack(spacing: 4) {
                        RoundedRectangle(cornerRadius: 1.5).fill(Color(hex: row.source.colorHex)).frame(width: 7, height: 7)
                        Text(row.source.displayName).foregroundStyle(ink.opacity(0.7))
                        Text(trendMetric == .cost ? TokenLedgerFormatting.usd(value) : TokenLedgerFormatting.tokens(Int(value)))
                            .foregroundStyle(ink.opacity(0.9))
                        if totalValue > 0 {
                            Text("\(Int((value / totalValue * 100).rounded()))%").foregroundStyle(ink.opacity(0.45))
                        }
                    }
                    .font(.system(size: 10.5, weight: .medium))
                    .monospacedDigit()
                    .lineLimit(1)
                    .fixedSize()
                }
            }

            dailyBreakdown(summary)
        }
    }

    /// The last days of the range, newest first, with the change from the day before.
    private func dailyBreakdown(_ summary: TokenLedgerSummary) -> some View {
        let days = Array(summary.days.reversed().prefix(7))
        let all = summary.days
        return VStack(spacing: 4) {
            HStack {
                Text(t("日期", "Date")).frame(width: 44, alignment: .leading)
                Text(t("主力", "Top tool")).frame(maxWidth: .infinity, alignment: .leading)
                Text("Token").frame(width: 60, alignment: .trailing)
                Text(t("成本", "Cost")).frame(width: 64, alignment: .trailing)
                Text(t("变化", "Delta")).frame(width: 50, alignment: .trailing)
            }
            .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
            .foregroundStyle(ink.opacity(0.4))
            ForEach(days) { day in
                let top = day.tokensBySource.max { $0.value < $1.value }?.key
                let index = all.firstIndex { $0.day == day.day } ?? 0
                let previous = index > 0 ? all[index - 1].tokens : 0
                HStack {
                    Text(shortDay(day.day)).frame(width: 44, alignment: .leading)
                    HStack(spacing: 4) {
                        if let top {
                            RoundedRectangle(cornerRadius: 1.5).fill(Color(hex: top.colorHex)).frame(width: 6, height: 6)
                            Text(top.displayName)
                        } else {
                            Text("—").foregroundStyle(ink.opacity(0.3))
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Text(TokenLedgerFormatting.tokens(day.tokens)).frame(width: 60, alignment: .trailing)
                    Text(TokenLedgerFormatting.usd(day.costUSD)).frame(width: 64, alignment: .trailing)
                    // "+1064%" used to wrap to "+1064" over "%".
                    deltaText(current: day.tokens, previous: previous)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .frame(width: 50, alignment: .trailing)
                }
                .font(.system(size: 11, design: .rounded))
                .monospacedDigit()
            }
        }
        .padding(.top, 4)
    }

    @ViewBuilder
    private func deltaText(current: Int, previous: Int) -> some View {
        if previous > 0 {
            let change = (Double(current) - Double(previous)) / Double(previous) * 100
            Text((change >= 0 ? "+" : "") + "\(Int(change.rounded()))%")
                .foregroundStyle(change >= 0 ? Color.green.opacity(0.85) : Color.red.opacity(0.85))
        } else {
            Text("—").foregroundStyle(ink.opacity(0.3))
        }
    }

    // MARK: - Subscriptions

    private func subscriptionsCard(now: Date) -> some View {
        let rows = store.payback(now: now, calendar: calendar)
        let monthlyFees = TokenSource.allCases.map { store.settings.fee(for: $0) }.reduce(0, +)
        let apiCost = rows.map(\.apiCostUSD).reduce(0, +)
        let paidCount = TokenSource.allCases.filter { store.settings.fee(for: $0) > 0 }.count
        let multiple = monthlyFees > 0 ? apiCost / monthlyFees : nil
        return card {
            HStack {
                label(t("每月订阅", "Monthly Spend"))
                Spacer()
                Text(now.formatted(.dateTime.year().month(.wide).locale(appLocale)))
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(ink.opacity(0.45))
            }
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(TokenLedgerFormatting.usd(monthlyFees))
                    .font(.system(size: 30, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                Text(t("/ 月", "/ mo"))
                    .font(.system(size: 12))
                    .foregroundStyle(ink.opacity(0.5))
            }
            Text("≈ " + TokenLedgerFormatting.usd(monthlyFees * 12) + t(" / 年 · \(paidCount) 个订阅", " / yr · \(paidCount) \(paidCount == 1 ? "subscription" : "subscriptions")",
                                                                                   ja: " / 年 · サブスク \(paidCount) 件",
                                                                                   fr: " / an · \(paidCount) \(paidCount == 1 ? "abonnement" : "abonnements")",
                                                                                   es: " / año · \(paidCount) \(paidCount == 1 ? "suscripción" : "suscripciones")",
                                                                                   ko: " / 년 · 구독 \(paidCount)개"))
                .font(.system(size: 10.5))
                .foregroundStyle(ink.opacity(0.45))

            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(t("本月按 API 价格计", "Usage at API prices"))
                        .font(.system(size: 10.5))
                        .foregroundStyle(ink.opacity(0.45))
                    Text(TokenLedgerFormatting.usd(apiCost))
                        .font(.system(size: 15, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 1) {
                    Text(multiple.map(TokenLedgerFormatting.multiple) ?? "—")
                        .font(.system(size: 24, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(multiple.map { $0 >= 1 } == true ? goodGreen : ink.opacity(0.6))
                        .shadow(color: multiple.map { $0 >= 1 } == true ? Color.green.opacity(0.45) : .clear, radius: 6)
                    Text(t("价值倍数", "value multiple"))
                        .font(.system(size: 10.5))
                        .foregroundStyle(ink.opacity(0.45))
                }
            }

            ForEach(TokenSource.allCases) { source in
                serviceRow(source, row: rows.first { $0.source == source })
            }

            footnote(t(
                "填入每月订阅费（美元），就能看到本月用量按 API 价格计是订阅费的几倍。",
                "Enter each monthly subscription fee (USD) to see how many times over this month's usage at API prices covers it."
            ))
        }
    }

    private func serviceRow(_ source: TokenSource, row: TokenPaybackRow?) -> some View {
        let fee = store.settings.fee(for: source)
        let cost = row?.apiCostUSD ?? 0
        let color = Color(hex: source.colorHex)
        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                PlatformIconView(platform: source.platform, size: 18, fallbackTint: color)
                VStack(alignment: .leading, spacing: 1) {
                    Text(source.subscriptionName)
                        .font(.system(size: 12.5, weight: .semibold))
                    Text(source.displayName)
                        .font(.system(size: 10))
                        .foregroundStyle(ink.opacity(0.4))
                }
                Spacer()
                HStack(spacing: 2) {
                    Text("$").foregroundStyle(ink.opacity(0.5))
                    TextField("", value: feeBinding(source), format: .number.precision(.fractionLength(0...2)), prompt: Text(t("月费", "Fee")))
                        .textFieldStyle(.roundedBorder)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 60)
                    Text(t("/月", "/mo"))
                        .font(.system(size: 10.5))
                        .foregroundStyle(ink.opacity(0.45))
                }
            }
            HStack(spacing: 8) {
                Text(fee > 0
                     ? t("付 \(TokenLedgerFormatting.usd(fee)) · 用量值 \(TokenLedgerFormatting.usd(cost))", "Pays \(TokenLedgerFormatting.usd(fee)) · usage worth \(TokenLedgerFormatting.usd(cost))",
                         ja: "支払 \(TokenLedgerFormatting.usd(fee)) · 利用額 \(TokenLedgerFormatting.usd(cost))",
                         fr: "Payé \(TokenLedgerFormatting.usd(fee)) · usage \(TokenLedgerFormatting.usd(cost))",
                         es: "Pagas \(TokenLedgerFormatting.usd(fee)) · uso \(TokenLedgerFormatting.usd(cost))",
                         ko: "결제 \(TokenLedgerFormatting.usd(fee)) · 사용 가치 \(TokenLedgerFormatting.usd(cost))")
                     : t("用量值 \(TokenLedgerFormatting.usd(cost))", "Usage worth \(TokenLedgerFormatting.usd(cost))",
                         ja: "利用額 \(TokenLedgerFormatting.usd(cost))", fr: "Usage \(TokenLedgerFormatting.usd(cost))",
                         es: "Uso \(TokenLedgerFormatting.usd(cost))", ko: "사용 가치 \(TokenLedgerFormatting.usd(cost))"))
                    .font(.system(size: 10.5))
                    .monospacedDigit()
                    .foregroundStyle(ink.opacity(0.5))
                Spacer()
                if let multiple = row?.multiple {
                    Text(TokenLedgerFormatting.multiple(multiple))
                        .font(.system(size: 13, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(multiple >= 1 ? goodGreen : ink.opacity(0.6))
                }
            }
            if fee > 0 {
                // How far this month's usage has gone past the fee (full bar = paid off).
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule().fill(ink.opacity(0.06))
                        Capsule()
                            .fill(LinearGradient(colors: [color.opacity(0.7), color], startPoint: .leading, endPoint: .trailing))
                            .frame(width: max(4, proxy.size.width * CGFloat(min(1, cost / fee)) * reveal))
                    }
                }
                .frame(height: 4)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(ink.opacity(0.04)))
    }

    private func feeBinding(_ source: TokenSource) -> Binding<Double?> {
        Binding(
            get: {
                let fee = store.settings.fee(for: source)
                return fee > 0 ? fee : nil
            },
            set: { store.settings.setFee($0 ?? 0, for: source) }
        )
    }

    // MARK: - Prices

    private var pricesCard: some View {
        card {
            DisclosureGroup(isExpanded: $showPrices) {
                priceEditor
            } label: {
                label(t("模型价目（美元 / 每百万 token）", "Model Rates (USD per 1M tokens)"))
            }
        }
    }

    private var priceEditor: some View {
        let models = store.modelNames()
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(t("模型", "Model")).frame(maxWidth: .infinity, alignment: .leading)
                ForEach(rateColumns, id: \.title) { column in
                    Text(column.title).frame(width: 54, alignment: .trailing)
                }
                Color.clear.frame(width: 18)
            }
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(ink.opacity(0.45))

            ForEach(models, id: \.self) { model in
                priceRow(model)
            }

            footnote(t(
                "内置价格为 2026 年 12 月的公开 API 价格。改动只影响这里的估算；点 ↺ 恢复内置价格。缓存写入按 5 分钟缓存计，1 小时缓存自动按比例换算。",
                "Built-in rates are public API prices as of December 2026. Changes affect these estimates only; ↺ restores the built-in rate. Cache writes are the 5-minute rate; the 1-hour rate scales with it."
            ))
        }
        .padding(.top, 8)
    }

    private struct RateColumn {
        let title: String
        let keyPath: WritableKeyPath<ModelPrice, Double>
    }

    private var rateColumns: [RateColumn] {
        [
            RateColumn(title: t("输入", "Input"), keyPath: \.input),
            RateColumn(title: t("输出", "Output"), keyPath: \.output),
            RateColumn(title: t("写缓存", "Write"), keyPath: \.cacheWrite5m),
            RateColumn(title: t("读缓存", "Read"), keyPath: \.cacheRead),
        ]
    }

    private func priceRow(_ model: String) -> some View {
        let custom = store.settings.override(for: model) != nil
        let price = store.settings.price(for: model)
        return HStack(spacing: 6) {
            HStack(spacing: 5) {
                Text(model)
                    .font(.system(size: 11, design: .monospaced))
                    .lineLimit(1)
                    .truncationMode(.middle)
                if price == nil {
                    unpricedBadge
                } else if custom {
                    Text(t("自订", "Custom"))
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(palette.accent.color)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            ForEach(rateColumns, id: \.title) { column in
                TextField("", value: rateBinding(model: model, keyPath: column.keyPath), format: .number.precision(.fractionLength(0...4)), prompt: Text("—"))
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.trailing)
                    .font(.system(size: 11).monospacedDigit())
                    .frame(width: 54)
            }

            Button {
                store.settings.setOverride(nil, for: model)
            } label: {
                Image(systemName: "arrow.uturn.backward").font(.system(size: 10.5, weight: .semibold))
            }
            .buttonStyle(.borderless)
            .frame(width: 18)
            .opacity(custom ? 1 : 0)
            .disabled(!custom)
            .help(t("恢复内置价格", "Restore built-in rate"))
        }
    }

    private func rateBinding(model: String, keyPath: WritableKeyPath<ModelPrice, Double>) -> Binding<Double?> {
        Binding(
            get: { store.settings.price(for: model)?[keyPath: keyPath] },
            set: { newValue in
                var price = store.settings.price(for: model)
                    ?? ModelPrice(input: 0, output: 0, cacheWrite5m: 0, cacheWrite1h: 0, cacheRead: 0)
                let value = ModelPrice.clean(newValue)
                if keyPath == \ModelPrice.cacheWrite5m {
                    // Keep the 1-hour rate in the same proportion (Anthropic: 2× vs 1.25× input).
                    let ratio = price.cacheWrite5m > 0 ? price.cacheWrite1h / price.cacheWrite5m : 1.6
                    price.cacheWrite1h = value * ratio
                }
                price[keyPath: keyPath] = value
                store.settings.setOverride(price, for: model)
            }
        )
    }

    // MARK: - Footer

    private var footer: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let last = store.lastScan {
                Text(t("更新于 ", "Updated ") + last.formatted(Date.FormatStyle(date: .omitted, time: .standard, locale: appLocale)))
                    .font(.system(size: 10.5))
                    .foregroundStyle(ink.opacity(0.4))
            }
            footnote(t(
                "只读取本机 Claude Code、Codex、Antigravity 日志里的模型名称与 token 数字，不读取对话内容，也不上传。金额按公开 API 价格估算，订阅实际不按此计费。",
                "Reads only model names and token counts from the local Claude Code, Codex and Antigravity logs — never conversation content, and nothing is uploaded. Amounts are estimates at public API rates; subscriptions are not billed this way."
            ))
        }
        .padding(.horizontal, 4)
    }
}

// MARK: - Flow layout

/// Left to right, wrapping to a new line instead of squeezing or truncating (legends).
private struct LedgerFlowLayout: Layout {
    var spacing: CGFloat = 10
    var lineSpacing: CGFloat = 4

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
                subviews[index].place(at: CGPoint(x: x, y: y + (line.height - size.height) / 2), anchor: .topLeading, proposal: ProposedViewSize(size))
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

// MARK: - Counting number

/// A number that counts up to its value when animated (the big totals).
private struct CountingText: View, Animatable {
    var value: Double
    let format: (Double) -> String

    var animatableData: Double {
        get { value }
        set { value = newValue }
    }

    var body: some View {
        Text(format(value))
    }
}

// MARK: - Sparkline

private struct Sparkline: View {
    @Environment(\.colorScheme) private var scheme
    private var ink: Color { scheme == .dark ? .white : .black }
    let values: [Double]
    let color: Color
    let glow: Color

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            // A three-minute moving average, drawn as a curve: the per-minute counts are spiky.
            let smoothed: [Double] = values.indices.map { index in
                let window = values[max(0, index - 1)...min(values.count - 1, index + 1)]
                return window.reduce(0, +) / Double(window.count)
            }
            let maxValue = max(1, smoothed.max() ?? 1)
            let points: [CGPoint] = smoothed.enumerated().map { index, value in
                CGPoint(
                    x: size.width * CGFloat(index) / CGFloat(max(1, smoothed.count - 1)),
                    y: size.height - 3 - (size.height - 8) * CGFloat(value / maxValue)
                )
            }
            ZStack {
                Path { path in
                    guard let first = points.first, let last = points.last else { return }
                    path.move(to: CGPoint(x: first.x, y: size.height))
                    path.addLine(to: first)
                    Self.addCurve(through: points, to: &path)
                    path.addLine(to: CGPoint(x: last.x, y: size.height))
                    path.closeSubpath()
                }
                .fill(LinearGradient(colors: [glow.opacity(0.32), glow.opacity(0)], startPoint: .top, endPoint: .bottom))
                Path { path in
                    guard let first = points.first else { return }
                    path.move(to: first)
                    Self.addCurve(through: points, to: &path)
                }
                .stroke(LinearGradient(colors: [color, glow], startPoint: .leading, endPoint: .trailing), style: StrokeStyle(lineWidth: 1.6, lineJoin: .round))
                if let last = points.last {
                    Circle()
                        .fill(scheme == .dark ? Color.white : glow)
                        .overlay(Circle().strokeBorder(Color.white, lineWidth: scheme == .dark ? 0 : 1))
                        .frame(width: 5, height: 5)
                        .shadow(color: glow, radius: 4)
                        .position(last)
                }
            }
        }
    }
}

extension Sparkline {
    /// Catmull-Rom through the points (the path is already at the first one).
    static func addCurve(through points: [CGPoint], to path: inout Path) {
        guard points.count > 1 else { return }
        for i in 0..<(points.count - 1) {
            let p0 = points[max(0, i - 1)], p1 = points[i], p2 = points[i + 1], p3 = points[min(points.count - 1, i + 2)]
            let c1 = CGPoint(x: p1.x + (p2.x - p0.x) / 6, y: p1.y + (p2.y - p0.y) / 6)
            let c2 = CGPoint(x: p2.x - (p3.x - p1.x) / 6, y: p2.y - (p3.y - p1.y) / 6)
            path.addCurve(to: p2, control1: c1, control2: c2)
        }
    }
}

// MARK: - Activity grid (skyline / heatmap)

/// The last `weeks` weeks as columns (oldest first) of seven days (Sunday first).
private struct ActivityGrid {
    enum Metric { case tokens, cost }

    struct Cell {
        let day: String
        let week: Int
        let weekday: Int
        let value: Double
        let isFuture: Bool
    }

    let cells: [Cell]
    let maxValue: Double
    let weeks: Int
    /// Week index where each month starts, with its short name.
    let monthStarts: [(week: Int, name: String)]
    let peakDay: String?

    init(daily: [String: (tokens: Int, costUSD: Double)], now: Date, calendar: Calendar, weeks: Int, metric: Metric, locale: Locale = .current) {
        self.weeks = weeks
        let today = calendar.startOfDay(for: now)
        let weekday = calendar.component(.weekday, from: today) - 1
        let firstDay = calendar.date(byAdding: .day, value: -(weeks - 1) * 7 - weekday, to: today) ?? today
        var cells: [Cell] = []
        var months: [(Int, String)] = []
        var lastMonth = -1
        let monthFormatter = DateFormatter()
        monthFormatter.locale = locale
        monthFormatter.setLocalizedDateFormatFromTemplate("MMM")
        var peak: (String, Double)?
        for week in 0..<weeks {
            for day in 0..<7 {
                guard let date = calendar.date(byAdding: .day, value: week * 7 + day, to: firstDay) else { continue }
                let key = TokenLedger.dayKey(date, calendar: calendar)
                let entry = daily[key]
                let value = metric == .cost ? (entry?.costUSD ?? 0) : Double(entry?.tokens ?? 0)
                cells.append(Cell(day: key, week: week, weekday: day, value: value, isFuture: date > today))
                if value > (peak?.1 ?? 0) { peak = (key, value) }
                let month = calendar.component(.month, from: date)
                if day == 0, month != lastMonth {
                    months.append((week, monthFormatter.string(from: date)))
                    lastMonth = month
                }
            }
        }
        self.cells = cells
        self.maxValue = max(cells.map(\.value).max() ?? 0, 1e-9)
        self.monthStarts = months
        self.peakDay = peak?.0
    }

    func intensity(_ cell: Cell) -> Double {
        cell.value <= 0 ? 0 : sqrt(cell.value / maxValue)
    }
}

/// Where the 3D skyline is seen from: turned `yaw` radians around the vertical axis, looking
/// down `pitch` radians from the horizon, magnified by `zoom`.
private struct SkylineCamera: Equatable {
    var yaw: Double
    var pitch: Double
    var zoom: Double

    /// A three-quarter view from the front left, high enough to see every row.
    static let initial = SkylineCamera(yaw: -0.42, pitch: 0.6, zoom: 1)
    static let pitchRange = 0.1...1.45
    static let zoomRange = 0.6...2.6
}

/// The skyline in 3D, projected for one camera: towers far to near (the painter's order), the
/// floor and the month labels. Shared by drawing and hover hit-testing so both agree.
private struct SkylineScene {
    struct Bar {
        let cell: ActivityGrid.Cell
        let level: Double
        /// Visible faces, back to front, each with its brightness (0...1).
        let faces: [(points: [CGPoint], shade: Double)]
        let top: [CGPoint]
        let topCenter: CGPoint
        let isEmpty: Bool
    }

    let bars: [Bar]
    let floor: [CGPoint]
    let labels: [(text: String, at: CGPoint)]

    /// One week / one day apart in world units; towers fill most of their square.
    private static let footprint = 0.76
    private static let maxHeight = 6.5
    /// Camera distance in world units: a gentle perspective, near rows a little larger.
    private static let cameraDistance = 62.0
    /// Light from the upper left front, fixed to the world: faces brighten and darken as the
    /// skyline turns.
    private static let light: (x: Double, y: Double, z: Double) = {
        let v = (x: -0.45, y: 0.82, z: 0.36)
        let n = (v.x * v.x + v.y * v.y + v.z * v.z).squareRoot()
        return (v.x / n, v.y / n, v.z / n)
    }()

    init(grid: ActivityGrid, size: CGSize, camera: SkylineCamera, progress: Double) {
        let weeks = Double(grid.weeks)
        // The same scale and framing at every angle (no "breathing" while turning): whatever
        // frames the starting view nicely, times the zoom.
        let fit = Self.fit(weeks: weeks, size: size)
        let scale = fit.scale * camera.zoom
        let viewCenter = (x: Double(size.width) / 2, y: Double(size.height) / 2)

        let view = Self.viewTransform(camera)
        func screen(_ v: (x: Double, y: Double, d: Double)) -> CGPoint {
            let unit = Self.unitScreen(v)
            return CGPoint(x: viewCenter.x + (unit.x - fit.center.x) * scale,
                           y: viewCenter.y + (unit.y - fit.center.y) * scale)
        }
        func project(_ x: Double, _ y: Double, _ z: Double) -> CGPoint { screen(view(x, y, z, true)) }

        func worldX(_ week: Int) -> Double { Double(week) - (weeks - 1) / 2 }
        func worldZ(_ day: Int) -> Double { Double(day) - 3 }

        let half = Self.footprint / 2
        var bars: [(depth: Double, bar: Bar)] = []
        bars.reserveCapacity(grid.cells.count)
        for cell in grid.cells {
            let x = worldX(cell.week), z = worldZ(cell.weekday)
            let level = grid.intensity(cell)
            let isEmpty = cell.isFuture || cell.value <= 0
            let h = isEmpty ? 0.03 : max(0.08, Self.maxHeight * level * progress)
            let x0 = x - half, x1 = x + half, z0 = z - half, z1 = z + half

            // Four sides, each with its outward normal; a side is drawn only when it faces the
            // camera (from its center toward the camera's spot in view space).
            let sides: [(corners: [(Double, Double)], normal: (Double, Double))] = [
                ([(x1, z0), (x1, z1)], (1, 0)),
                ([(x0, z1), (x0, z0)], (-1, 0)),
                ([(x1, z1), (x0, z1)], (0, 1)),
                ([(x0, z0), (x1, z0)], (0, -1)),
            ]
            var faces: [(points: [CGPoint], shade: Double, depth: Double)] = []
            for side in sides {
                let mx = (side.corners[0].0 + side.corners[1].0) / 2
                let mz = (side.corners[0].1 + side.corners[1].1) / 2
                let c = view(mx, h / 2, mz, true)
                let n = view(side.normal.0, 0, side.normal.1, false)
                let toCamera = (x: -c.x, y: -c.y, d: Self.cameraDistance - c.d)
                guard n.x * toCamera.x + n.y * toCamera.y + n.d * toCamera.d > 0 else { continue }
                let lambert = max(0, side.normal.0 * Self.light.x + side.normal.1 * Self.light.z)
                let points = [
                    project(side.corners[0].0, 0, side.corners[0].1),
                    project(side.corners[1].0, 0, side.corners[1].1),
                    project(side.corners[1].0, h, side.corners[1].1),
                    project(side.corners[0].0, h, side.corners[0].1),
                ]
                faces.append((points, 0.34 + 0.5 * lambert, c.d))
            }
            faces.sort { $0.depth < $1.depth }
            let top = [project(x0, h, z0), project(x1, h, z0), project(x1, h, z1), project(x0, h, z1)]
            let bar = Bar(
                cell: cell,
                level: level,
                faces: faces.map { ($0.points, $0.shade) },
                top: top,
                topCenter: project(x, h, z),
                isEmpty: isEmpty
            )
            // Painter's order by distance from the camera to the tower's foot: right from the
            // side and from straight above, where depth alone puts neighbours in the wrong order.
            let foot = view(x, 0, z, true)
            let distance = foot.x * foot.x + foot.y * foot.y + (Self.cameraDistance - foot.d) * (Self.cameraDistance - foot.d)
            bars.append((-distance, bar))
        }
        bars.sort { $0.depth < $1.depth }
        self.bars = bars.map(\.bar)

        let fx = (weeks / 2 + 0.6), fz = 4.0
        floor = [project(-fx, 0, -fz), project(fx, 0, -fz), project(fx, 0, fz), project(-fx, 0, fz)]
        // Month names along whichever long edge is nearer the camera, so they stay readable
        // when the skyline is turned around.
        let labelZ = view(0, 0, fz, true).d >= view(0, 0, -fz, true).d ? fz + 0.9 : -fz - 0.9
        labels = grid.monthStarts.map { month in
            (month.name, project(worldX(month.week) - 0.4, 0, labelZ))
        }
    }

    /// World (x right, y up, z toward the front) → view (x right, y up, d toward the camera),
    /// looking at a point a little above the floor's center.
    static func viewTransform(_ camera: SkylineCamera) -> (Double, Double, Double, Bool) -> (x: Double, y: Double, d: Double) {
        let cy = cos(camera.yaw), sy = sin(camera.yaw)
        let cp = cos(camera.pitch), sp = sin(camera.pitch)
        let lookAtHeight = 1.2
        return { x, y, z, translate in
            let x1 = x * cy + z * sy
            let z1 = -x * sy + z * cy
            let yy = translate ? y - lookAtHeight : y
            return (x1, yy * cp - z1 * sp, yy * sp + z1 * cp)
        }
    }

    /// A view-space point on screen at scale 1 (y down), with the gentle perspective applied.
    static func unitScreen(_ v: (x: Double, y: Double, d: Double)) -> (x: Double, y: Double) {
        let s = cameraDistance / max(1, cameraDistance - v.d)
        return (v.x * s, -v.y * s)
    }

    /// Scale and center that fit the starting view (floor, labels and the tallest possible
    /// towers) into `size` with a small margin.
    static func fit(weeks: Double, size: CGSize) -> (scale: Double, center: (x: Double, y: Double)) {
        let view = viewTransform(.initial)
        let fx = weeks / 2 + 0.6, fz = 4.9
        var minX = Double.infinity, maxX = -Double.infinity, minY = Double.infinity, maxY = -Double.infinity
        for x in [-fx, fx] {
            for z in [-fz, fz] {
                for y in [0, maxHeight] {
                    let p = unitScreen(view(x, y, z, true))
                    minX = min(minX, p.x); maxX = max(maxX, p.x)
                    minY = min(minY, p.y); maxY = max(maxY, p.y)
                }
            }
        }
        let scale = min(Double(size.width) * 0.95 / max(maxX - minX, 1e-6),
                        Double(size.height) * 0.95 / max(maxY - minY, 1e-6))
        return (scale, ((minX + maxX) / 2, (minY + maxY) / 2))
    }

    /// The day under `point`: the nearest tower whose top or a visible side contains it.
    func day(at point: CGPoint) -> ActivityGrid.Cell? {
        for bar in bars.reversed() where !bar.cell.isFuture {
            if Self.path(bar.top).contains(point) { return bar.cell }
            for face in bar.faces where Self.path(face.points).contains(point) { return bar.cell }
        }
        return nil
    }

    static func path(_ points: [CGPoint]) -> Path {
        var path = Path()
        path.addLines(points)
        path.closeSubpath()
        return path
    }
}

/// The 3D skyline, one tower per day: rows run back to front Sunday to Saturday, weeks left to
/// right. Drag to turn it (with momentum), pinch to zoom, double-click to bring it back; hover a
/// tower to see its day. Heights grow from the floor as `progress` animates to 1.
private struct SkylineView: View {
    @Environment(\.colorScheme) private var scheme
    private var ink: Color { scheme == .dark ? .white : .black }
    let grid: ActivityGrid
    let progress: Double
    let accent: Color
    let glow: Color
    let valueText: (ActivityGrid.Cell) -> String
    let resetHelp: String
    @Binding var hoveredDay: String?

    @State private var camera = SkylineCamera.initial
    @State private var dragStart: SkylineCamera?
    @State private var pinchStart: Double?
    @State private var hover: (cell: ActivityGrid.Cell, at: CGPoint)?
    @State private var isDragging = false

    private func clampPitch(_ value: Double) -> Double {
        min(max(value, SkylineCamera.pitchRange.lowerBound), SkylineCamera.pitchRange.upperBound)
    }

    private func drag(size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { value in
                if dragStart == nil {
                    dragStart = camera
                    isDragging = true
                    hover = nil
                    hoveredDay = nil
                    NSCursor.closedHand.set()
                }
                guard let start = dragStart else { return }
                // About 0.5° per point sideways, a little stiffer up and down.
                camera.yaw = start.yaw + Double(value.translation.width) * 0.0088
                camera.pitch = clampPitch(start.pitch + Double(value.translation.height) * 0.0062)
            }
            .onEnded { value in
                dragStart = nil
                isDragging = false
                NSCursor.openHand.set()
                // Momentum: keep turning toward where the flick was heading, easing out.
                let extraX = Double(value.predictedEndTranslation.width - value.translation.width)
                let extraY = Double(value.predictedEndTranslation.height - value.translation.height)
                guard abs(extraX) > 4 || abs(extraY) > 4 else { return }
                withAnimation(.timingCurve(0.16, 0.84, 0.32, 1, duration: 0.9)) {
                    camera.yaw += extraX * 0.0088 * 0.55
                    camera.pitch = clampPitch(camera.pitch + extraY * 0.0062 * 0.55)
                }
            }
    }

    private var magnify: some Gesture {
        MagnifyGesture()
            .onChanged { value in
                if pinchStart == nil { pinchStart = camera.zoom }
                let zoom = (pinchStart ?? 1) * Double(value.magnification)
                camera.zoom = min(max(zoom, SkylineCamera.zoomRange.lowerBound), SkylineCamera.zoomRange.upperBound)
            }
            .onEnded { _ in pinchStart = nil }
    }

    private func resetCamera() {
        withAnimation(.spring(response: 0.62, dampingFraction: 0.84)) {
            camera = .initial
        }
    }

    var body: some View {
        GeometryReader { proxy in
            SkylineCanvas(
                grid: grid,
                camera: camera,
                progress: progress,
                hoveredDay: isDragging ? nil : hoveredDay,
                accent: accent,
                glow: glow
            )
            .contentShape(Rectangle())
            .gesture(drag(size: proxy.size).simultaneously(with: magnify))
            .onTapGesture(count: 2) { resetCamera() }
            .onContinuousHover { phase in
                switch phase {
                case .active(let point):
                    if !isDragging { NSCursor.openHand.set() }
                    guard !isDragging else { return }
                    let scene = SkylineScene(grid: grid, size: proxy.size, camera: camera, progress: progress)
                    if let cell = scene.day(at: point) {
                        let bar = scene.bars.first { $0.cell.day == cell.day }
                        hover = (cell, bar?.topCenter ?? point)
                        if hoveredDay != cell.day { hoveredDay = cell.day }
                    } else {
                        hover = nil
                        if hoveredDay != nil { hoveredDay = nil }
                    }
                case .ended:
                    NSCursor.arrow.set()
                    hover = nil
                    hoveredDay = nil
                }
            }
            .overlay(alignment: .topLeading) {
                // The hovered day, just above its tower.
                if let hover, !isDragging {
                    Text(valueText(hover.cell))
                        .font(.system(size: 10.5, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(Color.black.opacity(0.72)))
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.18), lineWidth: 0.5))
                        .fixedSize()
                        .position(
                            x: min(max(hover.at.x, 50), proxy.size.width - 50),
                            y: max(hover.at.y - 16, 10)
                        )
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }
            }
            .overlay(alignment: .topTrailing) {
                // Back to the starting view once it has been turned or zoomed.
                if camera != .initial {
                    Button(action: resetCamera) {
                        Image(systemName: "scope")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(ink.opacity(0.75))
                            .frame(width: 22, height: 22)
                            .background(Circle().fill(ink.opacity(0.1)))
                    }
                    .buttonStyle(.plain)
                    .help(resetHelp)
                    .transition(.opacity.combined(with: .scale(scale: 0.8)))
                }
            }
            .animation(.easeOut(duration: 0.18), value: camera == .initial)
        }
        .clipped()
    }
}

/// Draws one frame of the skyline. Animatable, so a reset or a flick's momentum glides through
/// every angle in between instead of jumping.
private struct SkylineCanvas: View, Animatable {
    @Environment(\.colorScheme) private var scheme
    private var ink: Color { scheme == .dark ? .white : .black }
    let grid: ActivityGrid
    var camera: SkylineCamera
    var progress: Double
    let hoveredDay: String?
    let accent: Color
    let glow: Color

    var animatableData: AnimatablePair<Double, AnimatablePair<Double, AnimatablePair<Double, Double>>> {
        get { AnimatablePair(progress, AnimatablePair(camera.yaw, AnimatablePair(camera.pitch, camera.zoom))) }
        set {
            progress = newValue.first
            camera.yaw = newValue.second.first
            camera.pitch = newValue.second.second.first
            camera.zoom = newValue.second.second.second
        }
    }

    var body: some View {
        Canvas { context, size in
            let scene = SkylineScene(grid: grid, size: size, camera: camera, progress: progress)

            let floor = SkylineScene.path(scene.floor)
            context.fill(floor, with: .color(ink.opacity(0.025)))
            context.stroke(floor, with: .color(ink.opacity(0.07)), lineWidth: 0.6)

            for bar in scene.bars {
                let hovered = bar.cell.day == hoveredDay
                if bar.isEmpty {
                    let tile = SkylineScene.path(bar.top)
                    context.fill(tile, with: .color(ink.opacity(bar.cell.isFuture ? 0.025 : 0.065)))
                    if hovered { context.stroke(tile, with: .color(ink.opacity(0.8)), lineWidth: 1) }
                    continue
                }
                var color = blend(glow, accent, bar.level)
                if hovered { color = blend(color, .white, 0.3) }
                for face in bar.faces {
                    context.fill(SkylineScene.path(face.points), with: .color(blend(.black, color, face.shade)))
                }
                let top = SkylineScene.path(bar.top)
                context.fill(top, with: .color(blend(.black, color, 0.96)))
                if bar.level > 0.85, progress > 0.95 {
                    context.fill(top, with: .color(Color.white.opacity(0.3)))
                }
                // A hairline on the top edges keeps neighbouring towers apart.
                context.stroke(top, with: .color(Color.white.opacity(hovered ? 0.9 : 0.14)), lineWidth: hovered ? 1 : 0.5)
            }

            for label in scene.labels {
                context.draw(
                    Text(label.text).font(.system(size: 9.5, weight: .medium)).foregroundColor(ink.opacity(0.45)),
                    at: label.at,
                    anchor: .center
                )
            }
        }
    }
}

/// `a` → `b` by `t` (0...1), in sRGB.
private func blend(_ a: Color, _ b: Color, _ t: Double) -> Color {
    let ca = NSColor(a).usingColorSpace(.sRGB) ?? .white
    let cb = NSColor(b).usingColorSpace(.sRGB) ?? .white
    let f = CGFloat(min(max(t, 0), 1))
    return Color(
        .sRGB,
        red: Double(ca.redComponent + (cb.redComponent - ca.redComponent) * f),
        green: Double(ca.greenComponent + (cb.greenComponent - ca.greenComponent) * f),
        blue: Double(ca.blueComponent + (cb.blueComponent - ca.blueComponent) * f),
        opacity: 1
    )
}

/// The flat grid: one rounded square per day, brighter for busier days; hover shows the day.
private struct HeatmapView: View {
    @Environment(\.colorScheme) private var scheme
    private var ink: Color { scheme == .dark ? .white : .black }
    let grid: ActivityGrid
    let accent: Color
    let glow: Color
    @Binding var hoveredDay: String?

    var body: some View {
        GeometryReader { proxy in
            let labelHeight: CGFloat = 14
            let gap: CGFloat = 2.5
            let cell = min((proxy.size.width - gap * CGFloat(grid.weeks - 1)) / CGFloat(grid.weeks), (proxy.size.height - labelHeight - gap * 6) / 7)
            let step = cell + gap
            ZStack(alignment: .topLeading) {
                Canvas { context, _ in
                    for month in grid.monthStarts {
                        context.draw(
                            Text(month.name).font(.system(size: 9.5, weight: .medium)).foregroundColor(ink.opacity(0.45)),
                            at: CGPoint(x: CGFloat(month.week) * step, y: 0),
                            anchor: .topLeading
                        )
                    }
                    for item in grid.cells where !item.isFuture {
                        let rect = CGRect(x: CGFloat(item.week) * step, y: labelHeight + CGFloat(item.weekday) * step, width: cell, height: cell)
                        let level = grid.intensity(item)
                        let color = item.value > 0 ? blend(glow, accent, level).opacity(0.35 + 0.65 * level) : ink.opacity(0.06)
                        context.fill(Path(roundedRect: rect, cornerRadius: 2.5), with: .color(color))
                        if level > 0.8 {
                            context.fill(Path(roundedRect: rect, cornerRadius: 2.5), with: .color(Color.white.opacity((level - 0.8) * 1.2)))
                        }
                        if item.day == hoveredDay {
                            context.stroke(Path(roundedRect: rect.insetBy(dx: -1, dy: -1), cornerRadius: 3), with: .color(ink), lineWidth: 1.2)
                        }
                    }
                }
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                switch phase {
                case .active(let point):
                    let week = Int(point.x / step)
                    let day = Int((point.y - labelHeight) / step)
                    hoveredDay = grid.cells.first { $0.week == week && $0.weekday == day && !$0.isFuture }?.day
                case .ended:
                    hoveredDay = nil
                }
            }
        }
    }
}

// MARK: - Window visibility

/// Reports whether the window holding the page is on screen: shown and not closed, minimised or
/// fully covered (`occlusionState`). A key window always counts as visible.
private struct LedgerWindowVisibilityReader: NSViewRepresentable {
    @Binding var isVisible: Bool

    func makeNSView(context: Context) -> ReaderView {
        let view = ReaderView()
        view.onChange = { visible in
            if isVisible != visible { isVisible = visible }
        }
        return view
    }

    func updateNSView(_ view: ReaderView, context: Context) {
        view.onChange = { visible in
            if isVisible != visible { isVisible = visible }
        }
    }

    final class ReaderView: NSView {
        var onChange: ((Bool) -> Void)?
        private var observers: [NSObjectProtocol] = []

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            observers.forEach(NotificationCenter.default.removeObserver)
            observers = []
            guard let window else {
                report(false)
                return
            }
            let center = NotificationCenter.default
            observers.append(center.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.reportCurrent() }
            })
            observers.append(center.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.report(false) }
            })
            observers.append(center.addObserver(forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.report(true) }
            })
            reportCurrent()
        }

        private func reportCurrent() {
            guard let window else { return report(false) }
            report(window.isKeyWindow || (window.isVisible && window.occlusionState.contains(.visible)))
        }

        /// Deferred: the first report arrives while SwiftUI is still updating the view.
        private func report(_ visible: Bool) {
            DispatchQueue.main.async { [weak self] in self?.onChange?(visible) }
        }

        deinit {
            observers.forEach(NotificationCenter.default.removeObserver)
        }
    }
}
