import Foundation

// MARK: - Sources and counts

/// A local tool whose own logs carry per-request token counts. Only numeric fields are read from
/// those logs; prompts and replies are never parsed or kept.
public enum TokenSource: String, Codable, CaseIterable, Identifiable, Sendable {
    case claudeCode
    case codex
    case antigravity

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .claudeCode: return "Claude Code"
        case .codex: return "Codex"
        case .antigravity: return "Antigravity"
        }
    }

    /// The subscription that pays for this tool, named in the payback rows.
    public var subscriptionName: String {
        switch self {
        case .claudeCode: return "Claude"
        case .codex: return "ChatGPT"
        case .antigravity: return "Google AI"
        }
    }

    /// The usage platform whose icon stands for this source.
    public var platform: AIPlatform {
        switch self {
        case .claudeCode: return .claude
        case .codex: return .chatgpt
        case .antigravity: return .antigravity
        }
    }

    public var colorHex: String {
        switch self {
        case .claudeCode: return "#D97757"
        case .codex: return "#10A37F"
        case .antigravity: return "#4C8DF6"
        }
    }
}

/// Token counts of one or more requests, split the way providers bill them.
public struct TokenCounts: Codable, Equatable, Hashable, Sendable {
    /// Input not served from or written to the cache.
    public var input: Int
    public var output: Int
    public var cacheWrite5m: Int
    public var cacheWrite1h: Int
    public var cacheRead: Int

    public init(input: Int = 0, output: Int = 0, cacheWrite5m: Int = 0, cacheWrite1h: Int = 0, cacheRead: Int = 0) {
        self.input = input
        self.output = output
        self.cacheWrite5m = cacheWrite5m
        self.cacheWrite1h = cacheWrite1h
        self.cacheRead = cacheRead
    }

    enum CodingKeys: String, CodingKey {
        case input = "i", output = "o", cacheWrite5m = "w5", cacheWrite1h = "w1", cacheRead = "r"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        input = c.lenient(Int.self, forKey: .input) ?? 0
        output = c.lenient(Int.self, forKey: .output) ?? 0
        cacheWrite5m = c.lenient(Int.self, forKey: .cacheWrite5m) ?? 0
        cacheWrite1h = c.lenient(Int.self, forKey: .cacheWrite1h) ?? 0
        cacheRead = c.lenient(Int.self, forKey: .cacheRead) ?? 0
    }

    public var cacheWrite: Int { cacheWrite5m + cacheWrite1h }
    public var total: Int { input + output + cacheWrite + cacheRead }
    public var isZero: Bool { total == 0 }

    /// Share of all prompt tokens that came from the cache; nil when there was no prompt.
    public var cacheHitRate: Double? {
        let prompt = input + cacheWrite + cacheRead
        guard prompt > 0 else { return nil }
        return Double(cacheRead) / Double(prompt)
    }

    public static func + (lhs: TokenCounts, rhs: TokenCounts) -> TokenCounts {
        TokenCounts(
            input: lhs.input + rhs.input,
            output: lhs.output + rhs.output,
            cacheWrite5m: lhs.cacheWrite5m + rhs.cacheWrite5m,
            cacheWrite1h: lhs.cacheWrite1h + rhs.cacheWrite1h,
            cacheRead: lhs.cacheRead + rhs.cacheRead
        )
    }

    public static func += (lhs: inout TokenCounts, rhs: TokenCounts) {
        lhs = lhs + rhs
    }
}

/// One model request as found in a local log.
public struct TokenUsageRecord: Codable, Equatable, Sendable {
    /// Local calendar day, `yyyy-MM-dd` (sorts as a string).
    public var day: String
    public var source: TokenSource
    public var model: String
    public var counts: TokenCounts
    /// Set where a log can repeat the same request (Claude Code: message id + request id).
    public var dedupKey: String?
    /// When the request finished, seconds since 1970 (live speed, active time).
    public var time: Double?

    public init(day: String, source: TokenSource, model: String, counts: TokenCounts, dedupKey: String? = nil, time: Double? = nil) {
        self.day = day
        self.source = source
        self.model = model
        self.counts = counts
        self.dedupKey = dedupKey
        self.time = time
    }

    enum CodingKeys: String, CodingKey {
        case day = "d", source = "s", model = "m", counts = "c", dedupKey = "k", time = "t"
    }
}

// MARK: - Prices

/// USD per million tokens.
public struct ModelPrice: Codable, Equatable, Hashable, Sendable {
    public var input: Double
    public var output: Double
    public var cacheWrite5m: Double
    public var cacheWrite1h: Double
    public var cacheRead: Double

    public init(input: Double, output: Double, cacheWrite5m: Double? = nil, cacheWrite1h: Double? = nil, cacheRead: Double) {
        self.input = input
        self.output = output
        self.cacheWrite5m = cacheWrite5m ?? input * 1.25
        self.cacheWrite1h = cacheWrite1h ?? input * 2
        self.cacheRead = cacheRead
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        input = Self.clean(c.lenient(Double.self, forKey: .input))
        output = Self.clean(c.lenient(Double.self, forKey: .output))
        cacheWrite5m = Self.clean(c.lenient(Double.self, forKey: .cacheWrite5m))
        cacheWrite1h = Self.clean(c.lenient(Double.self, forKey: .cacheWrite1h))
        cacheRead = Self.clean(c.lenient(Double.self, forKey: .cacheRead))
    }

    /// Negative, NaN or infinite rates read as 0.
    public static func clean(_ value: Double?) -> Double {
        guard let value, value.isFinite, value >= 0 else { return 0 }
        return value
    }

    public func cost(of c: TokenCounts) -> Double {
        (Double(c.input) * input
            + Double(c.output) * output
            + Double(c.cacheWrite5m) * cacheWrite5m
            + Double(c.cacheWrite1h) * cacheWrite1h
            + Double(c.cacheRead) * cacheRead) / 1_000_000
    }
}

public struct BuiltInModelPrice: Sendable, Equatable {
    /// Matches this model id and any id that continues it with a non-digit
    /// (`claude-sonnet-5-5` also covers `claude-sonnet-5-5-medium`).
    public let prefix: String
    public let price: ModelPrice
}

public enum TokenPricing {
    /// Public list prices (USD per 1M tokens) as of December 2026. API-equivalent estimates only:
    /// subscriptions are not billed this way. Cache writes default to 1.25× (5 min) / 2× (1 h) of input.
    public static let builtIn: [BuiltInModelPrice] = [
        // Anthropic
        .init(prefix: "claude-fable-5-2", price: ModelPrice(input: 8, output: 40, cacheWrite5m: 10, cacheWrite1h: 16, cacheRead: 0.20)),
        .init(prefix: "claude-mythos-5-2", price: ModelPrice(input: 8, output: 40, cacheWrite5m: 10, cacheWrite1h: 16, cacheRead: 0.20)),
        .init(prefix: "claude-fable-5-1", price: ModelPrice(input: 10, output: 50, cacheRead: 0.25)),
        .init(prefix: "claude-mythos-5-1", price: ModelPrice(input: 10, output: 50, cacheRead: 0.25)),
        .init(prefix: "claude-fable-5", price: ModelPrice(input: 10, output: 50, cacheRead: 1.00)),
        .init(prefix: "claude-mythos-5", price: ModelPrice(input: 10, output: 50, cacheRead: 1.00)),
        .init(prefix: "claude-opus-5-5", price: ModelPrice(input: 4, output: 20, cacheRead: 0.20)),
        .init(prefix: "claude-opus-5", price: ModelPrice(input: 5, output: 25, cacheRead: 0.50)),
        .init(prefix: "claude-opus-4-8", price: ModelPrice(input: 5, output: 25, cacheRead: 0.50)),
        .init(prefix: "claude-opus-4-7", price: ModelPrice(input: 5, output: 25, cacheRead: 0.50)),
        .init(prefix: "claude-opus-4-6", price: ModelPrice(input: 5, output: 25, cacheRead: 0.50)),
        .init(prefix: "claude-opus-4-5", price: ModelPrice(input: 5, output: 25, cacheRead: 0.50)),
        .init(prefix: "claude-opus-4", price: ModelPrice(input: 15, output: 75, cacheRead: 1.50)),
        .init(prefix: "claude-sonnet-5-5", price: ModelPrice(input: 2, output: 10, cacheRead: 0.10)),
        .init(prefix: "claude-sonnet-5", price: ModelPrice(input: 2, output: 10, cacheRead: 0.20)),
        .init(prefix: "claude-sonnet-4", price: ModelPrice(input: 3, output: 15, cacheRead: 0.30)),
        .init(prefix: "claude-haiku-5-5", price: ModelPrice(input: 0.10, output: 0.50, cacheRead: 0.01)),
        .init(prefix: "claude-haiku-4-5", price: ModelPrice(input: 1, output: 5, cacheRead: 0.10)),
        // OpenAI (Codex)
        .init(prefix: "gpt-6-astra", price: ModelPrice(input: 10, output: 50, cacheWrite5m: 12.5, cacheWrite1h: 12.5, cacheRead: 1.00)),
        .init(prefix: "gpt-6.1-sol", price: ModelPrice(input: 2, output: 10, cacheWrite5m: 2.5, cacheWrite1h: 2.5, cacheRead: 0.10)),
        .init(prefix: "gpt-6.1-terra", price: ModelPrice(input: 1, output: 5, cacheWrite5m: 1.25, cacheWrite1h: 1.25, cacheRead: 0.05)),
        // Google (Antigravity), Vertex AI global endpoint
        .init(prefix: "gemini-4-neon", price: ModelPrice(input: 3, output: 15, cacheWrite5m: 3.75, cacheWrite1h: 3.75, cacheRead: 0.15)),
        .init(prefix: "gemini-4-hydrogen", price: ModelPrice(input: 1.5, output: 7.5, cacheWrite5m: 1.875, cacheWrite1h: 1.875, cacheRead: 0.075)),
        .init(prefix: "gemini-4-carbon", price: ModelPrice(input: 4, output: 20, cacheWrite5m: 4, cacheWrite1h: 4, cacheRead: 0.20)),
        .init(prefix: "gemini-4-argon", price: ModelPrice(input: 4, output: 20, cacheWrite5m: 4, cacheWrite1h: 4, cacheRead: 0.20)),
    ]

    public static func normalizedModel(_ model: String) -> String {
        model.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// The longest built-in prefix that matches, so `claude-opus-5-5` wins over `claude-opus-5`.
    public static func builtInPrice(for model: String) -> BuiltInModelPrice? {
        let id = normalizedModel(model)
        var best: BuiltInModelPrice?
        for entry in builtIn where matches(id, prefix: entry.prefix) {
            if entry.prefix.count > (best?.prefix.count ?? -1) {
                best = entry
            }
        }
        return best
    }

    static func matches(_ id: String, prefix: String) -> Bool {
        guard id.hasPrefix(prefix) else { return false }
        guard let next = id.dropFirst(prefix.count).first else { return true }
        return !next.isNumber
    }

    /// The user's own rate for this model first, then the built-in list; nil means "unpriced".
    public static func price(for model: String, overrides: [String: ModelPrice]) -> ModelPrice? {
        overrides[normalizedModel(model)] ?? builtInPrice(for: model)?.price
    }
}

// MARK: - Settings

/// What the user typed into the Token Ledger page: their own rates and subscription fees.
/// Light or dark Token Ledger page; `.auto` follows the app's appearance.
public enum LedgerAppearance: String, Codable, CaseIterable, Equatable, Sendable {
    case auto, light, dark

    public func displayName(language: ResolvedLanguage) -> String {
        switch self {
        case .auto: return L10n.t("跟随外观", "Match Appearance", language: language)
        case .light: return L10n.t("浅色", "Light", language: language)
        case .dark: return L10n.t("深色", "Dark", language: language)
        }
    }

    /// Whether the page is dark, given the app's own appearance.
    public func isDark(appIsDark: Bool) -> Bool {
        switch self {
        case .auto: return appIsDark
        case .light: return false
        case .dark: return true
        }
    }
}

public struct TokenLedgerSettings: Codable, Equatable, Sendable {
    /// Keyed by `TokenPricing.normalizedModel`.
    public var priceOverrides: [String: ModelPrice] = [:]
    /// Monthly subscription fee in USD, keyed by `TokenSource.rawValue`.
    public var monthlyFees: [String: Double] = [:]
    public var appearance: LedgerAppearance = .auto

    public init(priceOverrides: [String: ModelPrice] = [:], monthlyFees: [String: Double] = [:]) {
        self.priceOverrides = priceOverrides
        self.monthlyFees = monthlyFees
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        priceOverrides = c.lenient([String: ModelPrice].self, forKey: .priceOverrides) ?? [:]
        monthlyFees = (c.lenient([String: Double].self, forKey: .monthlyFees) ?? [:])
            .filter { $0.value.isFinite && $0.value > 0 }
        appearance = c.lenient(LedgerAppearance.self, forKey: .appearance) ?? .auto
    }

    public func fee(for source: TokenSource) -> Double {
        monthlyFees[source.rawValue] ?? 0
    }

    /// 0, negative or not-a-number clears the fee.
    public mutating func setFee(_ fee: Double, for source: TokenSource) {
        if fee.isFinite, fee > 0 {
            monthlyFees[source.rawValue] = fee
        } else {
            monthlyFees.removeValue(forKey: source.rawValue)
        }
    }

    public func override(for model: String) -> ModelPrice? {
        priceOverrides[TokenPricing.normalizedModel(model)]
    }

    /// nil restores the built-in rate.
    public mutating func setOverride(_ price: ModelPrice?, for model: String) {
        let key = TokenPricing.normalizedModel(model)
        if let price, price != TokenPricing.builtInPrice(for: model)?.price {
            priceOverrides[key] = price
        } else {
            priceOverrides.removeValue(forKey: key)
        }
    }

    public func price(for model: String) -> ModelPrice? {
        TokenPricing.price(for: model, overrides: priceOverrides)
    }
}

// MARK: - Ranges

public enum TokenLedgerRange: String, CaseIterable, Identifiable, Sendable {
    case today
    case yesterday
    case thisWeek
    case last7Days
    case last30Days
    case thisMonth
    case all

    public var id: String { rawValue }

    public func displayName(language: ResolvedLanguage) -> String {
        switch self {
        case .today: return L10n.t("今天", "Today", language: language)
        case .yesterday: return L10n.t("昨天", "Yesterday", language: language)
        case .thisWeek: return L10n.t("本周", "This Week", language: language)
        case .last7Days: return L10n.t("7 天", "7 Days", language: language)
        case .last30Days: return L10n.t("30 天", "30 Days", language: language)
        case .thisMonth: return L10n.t("本月", "This Month", language: language)
        case .all: return L10n.t("全部", "All Time", language: language)
        }
    }

    /// First day included, as a day key; nil for all time.
    public func firstDay(now: Date, calendar: Calendar) -> String? {
        let today = calendar.startOfDay(for: now)
        switch self {
        case .today:
            return TokenLedger.dayKey(today, calendar: calendar)
        case .yesterday:
            return calendar.date(byAdding: .day, value: -1, to: today).map { TokenLedger.dayKey($0, calendar: calendar) }
        case .thisWeek:
            return calendar.dateInterval(of: .weekOfYear, for: now).map { TokenLedger.dayKey($0.start, calendar: calendar) }
        case .last7Days:
            return calendar.date(byAdding: .day, value: -6, to: today).map { TokenLedger.dayKey($0, calendar: calendar) }
        case .last30Days:
            return calendar.date(byAdding: .day, value: -29, to: today).map { TokenLedger.dayKey($0, calendar: calendar) }
        case .thisMonth:
            return calendar.dateInterval(of: .month, for: now).map { TokenLedger.dayKey($0.start, calendar: calendar) }
        case .all:
            return nil
        }
    }

    /// Last day included: yesterday for `.yesterday`, otherwise today.
    public func lastDay(now: Date, calendar: Calendar) -> String {
        let today = calendar.startOfDay(for: now)
        if self == .yesterday, let yesterday = calendar.date(byAdding: .day, value: -1, to: today) {
            return TokenLedger.dayKey(yesterday, calendar: calendar)
        }
        return TokenLedger.dayKey(today, calendar: calendar)
    }
}

// MARK: - Summary

public struct TokenLedgerSummary: Equatable, Sendable {
    public struct SourceRow: Equatable, Sendable, Identifiable {
        public var source: TokenSource
        public var counts: TokenCounts
        public var requests: Int
        public var costUSD: Double
        public var id: TokenSource { source }
    }

    public struct ModelRow: Equatable, Sendable, Identifiable {
        public var model: String
        public var source: TokenSource
        public var counts: TokenCounts
        public var requests: Int
        /// nil when the model has no price.
        public var costUSD: Double?
        public var id: String { source.rawValue + "|" + model }
    }

    public struct DayRow: Equatable, Sendable, Identifiable {
        public var day: String
        public var date: Date
        public var tokensBySource: [TokenSource: Int]
        public var costBySource: [TokenSource: Double]
        public var id: String { day }
        public var tokens: Int { tokensBySource.values.reduce(0, +) }
        public var costUSD: Double { costBySource.values.reduce(0, +) }
    }

    public var totals = TokenCounts()
    public var requests = 0
    /// API-equivalent cost of the priced models.
    public var costUSD: Double = 0
    /// Tokens of models with no price, left out of `costUSD`.
    public var unpricedTokens = 0
    public var bySource: [SourceRow] = []
    public var byModel: [ModelRow] = []
    /// Every day of the range in order, empty days included (all-time: first to last active day).
    public var days: [DayRow] = []
    public var activeDays = 0
    /// Consecutive active days ending today (or yesterday, when today has nothing yet).
    public var streakDays = 0
    public var peakDay: DayRow?
    /// Time spent working with a model: gaps of up to 5 minutes between requests, added up.
    public var activeSeconds: Double = 0
    /// The model with the most tokens in the range.
    public var topModel: String?

    public var isEmpty: Bool { requests == 0 }
}

public struct TokenVelocity: Equatable, Sendable {
    public struct ModelRate: Equatable, Sendable, Identifiable {
        public var model: String
        public var source: TokenSource
        public var tokensPerSecond: Double
        public var id: String { model }
    }

    /// Tokens finished in each minute, oldest first.
    public var perMinute: [Int]
    /// Over the last five minutes.
    public var tokensPerSecond: Double
    public var models: [ModelRate]

    public var isActive: Bool { tokensPerSecond > 0 }
}

public struct TokenPaybackRow: Equatable, Sendable, Identifiable {
    public var source: TokenSource
    public var apiCostUSD: Double
    public var feeUSD: Double
    public var id: TokenSource { source }
    /// How many times over the subscription paid for itself; nil without a fee.
    public var multiple: Double? { feeUSD > 0 ? apiCostUSD / feeUSD : nil }
}

public enum TokenLedger {
    public static func dayKey(_ date: Date, calendar: Calendar) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    public static func date(fromDayKey key: String, calendar: Calendar) -> Date? {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    /// Drops repeats of a request (same `dedupKey`); zero-token records go too. Of the repeats, the
    /// one with the most tokens is kept, in the place of the first: Claude Code writes a streamed
    /// reply as several lines, and an early line can carry the output count of the reply so far
    /// (keeping the first under-counted output tokens by about 1.7% on real logs).
    public static func dedupe(_ records: [TokenUsageRecord]) -> [TokenUsageRecord] {
        var result: [TokenUsageRecord] = []
        result.reserveCapacity(records.count)
        var indexByKey: [String: Int] = [:]
        for record in records where !record.counts.isZero {
            guard let key = record.dedupKey else {
                result.append(record)
                continue
            }
            if let index = indexByKey[key] {
                if record.counts.total > result[index].counts.total {
                    result[index] = record
                }
            } else {
                indexByKey[key] = result.count
                result.append(record)
            }
        }
        return result
    }

    public static func summarize(
        _ records: [TokenUsageRecord],
        range: TokenLedgerRange,
        now: Date,
        calendar: Calendar,
        settings: TokenLedgerSettings
    ) -> TokenLedgerSummary {
        let first = range.firstDay(now: now, calendar: calendar)
        let lastKey = range.lastDay(now: now, calendar: calendar)
        let inRange = records.filter { record in
            if let first, record.day < first { return false }
            return record.day <= lastKey
        }

        var summary = TokenLedgerSummary()
        var sources: [TokenSource: TokenLedgerSummary.SourceRow] = [:]
        var models: [String: TokenLedgerSummary.ModelRow] = [:]
        var dayTokens: [String: [TokenSource: Int]] = [:]
        var dayCosts: [String: [TokenSource: Double]] = [:]
        var priceCache: [String: ModelPrice?] = [:]

        for record in inRange {
            let price: ModelPrice?
            if let cached = priceCache[record.model] {
                price = cached
            } else {
                price = settings.price(for: record.model)
                priceCache[record.model] = price
            }
            let cost = price?.cost(of: record.counts)
            let tokens = record.counts.total

            summary.totals += record.counts
            summary.requests += 1
            if let cost { summary.costUSD += cost } else { summary.unpricedTokens += tokens }

            var s = sources[record.source] ?? .init(source: record.source, counts: TokenCounts(), requests: 0, costUSD: 0)
            s.counts += record.counts
            s.requests += 1
            s.costUSD += cost ?? 0
            sources[record.source] = s

            let modelKey = record.source.rawValue + "|" + record.model
            var m = models[modelKey] ?? .init(model: record.model, source: record.source, counts: TokenCounts(), requests: 0, costUSD: price == nil ? nil : 0)
            m.counts += record.counts
            m.requests += 1
            if let cost { m.costUSD = (m.costUSD ?? 0) + cost }
            models[modelKey] = m

            dayTokens[record.day, default: [:]][record.source, default: 0] += tokens
            dayCosts[record.day, default: [:]][record.source, default: 0] += cost ?? 0
        }

        summary.bySource = TokenSource.allCases.compactMap { sources[$0] }.filter { $0.requests > 0 }
        summary.byModel = models.values.sorted { lhs, rhs in
            let l = lhs.costUSD ?? -1, r = rhs.costUSD ?? -1
            if l != r { return l > r }
            if lhs.counts.total != rhs.counts.total { return lhs.counts.total > rhs.counts.total }
            return lhs.id < rhs.id
        }

        // Day rows: the whole range, empty days included, so a chart keeps its time axis.
        let startKey = first ?? dayTokens.keys.min()
        if let startKey, let start = date(fromDayKey: startKey, calendar: calendar) {
            let end = date(fromDayKey: lastKey, calendar: calendar) ?? calendar.startOfDay(for: now)
            var day = start
            var guardCount = 0
            while day <= end, guardCount < 4000 {
                let key = dayKey(day, calendar: calendar)
                summary.days.append(.init(
                    day: key,
                    date: day,
                    tokensBySource: dayTokens[key] ?? [:],
                    costBySource: dayCosts[key] ?? [:]
                ))
                guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
                day = next
                guardCount += 1
            }
        }

        summary.activeDays = dayTokens.count
        summary.peakDay = summary.days.filter { $0.tokens > 0 }.max { lhs, rhs in
            lhs.costUSD != rhs.costUSD ? lhs.costUSD < rhs.costUSD : lhs.tokens < rhs.tokens
        }
        summary.streakDays = streak(activeDays: Set(records.map(\.day)), now: now, calendar: calendar)
        summary.activeSeconds = activeSeconds(inRange.compactMap(\.time))
        var modelTokens: [String: Int] = [:]
        for record in inRange { modelTokens[record.model, default: 0] += record.counts.total }
        summary.topModel = modelTokens.max { $0.value != $1.value ? $0.value < $1.value : $0.key > $1.key }?.key
        return summary
    }

    /// Adds up the gaps between consecutive requests that are at most `maxGap` apart.
    public static func activeSeconds(_ times: [Double], maxGap: Double = 300) -> Double {
        let sorted = times.sorted()
        var total: Double = 0
        for (a, b) in zip(sorted, sorted.dropFirst()) where b - a <= maxGap {
            total += b - a
        }
        return total
    }

    /// Tokens and API-equivalent cost per day, all time (the activity heatmap / skyline).
    public static func dailyTotals(_ records: [TokenUsageRecord], settings: TokenLedgerSettings) -> [String: (tokens: Int, costUSD: Double)] {
        var result: [String: (tokens: Int, costUSD: Double)] = [:]
        var priceCache: [String: ModelPrice?] = [:]
        for record in records {
            let price: ModelPrice?
            if let cached = priceCache[record.model] { price = cached } else {
                price = settings.price(for: record.model)
                priceCache[record.model] = price
            }
            var entry = result[record.day] ?? (0, 0)
            entry.tokens += record.counts.total
            entry.costUSD += price?.cost(of: record.counts) ?? 0
            result[record.day] = entry
        }
        return result
    }

    /// Live speed: tokens per minute for the last `minutes` minutes (oldest first), the rate over
    /// the last five minutes, and that rate per model.
    public static func velocity(_ records: [TokenUsageRecord], now: Date, minutes: Int = 60) -> TokenVelocity {
        let end = now.timeIntervalSince1970
        let start = end - Double(minutes * 60)
        var buckets = Array(repeating: 0, count: max(1, minutes))
        var recent: [String: (source: TokenSource, tokens: Int)] = [:]
        var recentTotal = 0
        for record in records {
            guard let time = record.time, time > start, time <= end else { continue }
            let index = min(buckets.count - 1, max(0, Int((time - start) / 60)))
            buckets[index] += record.counts.total
            if time > end - 300 {
                recentTotal += record.counts.total
                var entry = recent[record.model] ?? (record.source, 0)
                entry.tokens += record.counts.total
                recent[record.model] = entry
            }
        }
        let models = recent
            .map { TokenVelocity.ModelRate(model: $0.key, source: $0.value.source, tokensPerSecond: Double($0.value.tokens) / 300) }
            .sorted { $0.tokensPerSecond != $1.tokensPerSecond ? $0.tokensPerSecond > $1.tokensPerSecond : $0.model < $1.model }
        return TokenVelocity(perMinute: buckets, tokensPerSecond: Double(recentTotal) / 300, models: models)
    }

    /// Consecutive active days ending today, or ending yesterday while today is still empty.
    public static func streak(activeDays: Set<String>, now: Date, calendar: Calendar) -> Int {
        var day = calendar.startOfDay(for: now)
        if !activeDays.contains(dayKey(day, calendar: calendar)) {
            guard let yesterday = calendar.date(byAdding: .day, value: -1, to: day) else { return 0 }
            day = yesterday
        }
        var count = 0
        while activeDays.contains(dayKey(day, calendar: calendar)), count < 4000 {
            count += 1
            guard let previous = calendar.date(byAdding: .day, value: -1, to: day) else { break }
            day = previous
        }
        return count
    }

    /// This calendar month's API-equivalent cost against each subscription fee, for every source
    /// that has usage or a fee.
    public static func payback(
        _ records: [TokenUsageRecord],
        now: Date,
        calendar: Calendar,
        settings: TokenLedgerSettings
    ) -> [TokenPaybackRow] {
        let month = summarize(records, range: .thisMonth, now: now, calendar: calendar, settings: settings)
        return TokenSource.allCases.compactMap { source in
            let cost = month.bySource.first { $0.source == source }?.costUSD ?? 0
            let fee = settings.fee(for: source)
            guard cost > 0 || fee > 0 else { return nil }
            return TokenPaybackRow(source: source, apiCostUSD: cost, feeUSD: fee)
        }
    }
}

// MARK: - Formatting

public enum TokenLedgerFormatting {
    /// 999 / 12.3K / 4.56M / 1.2B
    public static func tokens(_ value: Int) -> String {
        let v = Double(value)
        switch abs(v) {
        case ..<1_000: return "\(value)"
        case ..<1_000_000: return trimmed(v / 1_000) + "K"
        case ..<1_000_000_000: return trimmed(v / 1_000_000) + "M"
        default: return trimmed(v / 1_000_000_000) + "B"
        }
    }

    private static func trimmed(_ v: Double) -> String {
        let digits = v >= 100 ? 0 : (v >= 10 ? 1 : 2)
        var s = String(format: "%.\(digits)f", v)
        if s.contains(".") {
            while s.hasSuffix("0") { s.removeLast() }
            if s.hasSuffix(".") { s.removeLast() }
        }
        return s
    }

    /// 1,207,302,141
    public static func grouped(_ value: Int) -> String {
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en_US")
        formatter.numberStyle = .decimal
        return formatter.string(from: NSNumber(value: value)) ?? "\(value)"
    }

    /// 32h 18m / 45m / 0m
    public static func duration(_ seconds: Double) -> String {
        let minutes = Int((max(0, seconds) / 60).rounded())
        let h = minutes / 60, m = minutes % 60
        return h > 0 ? "\(h)h \(m)m" : "\(m)m"
    }

    /// $0.42 / $12.30 / $1,234 / $12.3K
    public static func usd(_ value: Double) -> String {
        guard value.isFinite else { return "$0" }
        if value >= 100_000 { return "$" + trimmed(value / 1_000) + "K" }
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en_US")
        formatter.numberStyle = .decimal
        formatter.roundingMode = .halfUp
        formatter.minimumFractionDigits = value >= 1_000 ? 0 : 2
        formatter.maximumFractionDigits = value >= 1_000 ? 0 : 2
        return "$" + (formatter.string(from: NSNumber(value: value)) ?? String(format: "%.2f", value))
    }

    /// 3.4× / 12×
    public static func multiple(_ value: Double) -> String {
        guard value.isFinite else { return "—" }
        return (value >= 10 ? String(format: "%.0f", value) : String(format: "%.1f", value)) + "×"
    }
}
