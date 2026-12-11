import Foundation
import FocusIslandCore

/// Token Ledger: the three log parsers (numbers only, dedup, model carry-over), price matching and
/// overrides, range / streak / payback math, formatting, settings decoding and the file cache.
extension FocusIslandTestRunner {
    static func runTokenLedgerTests(_ harness: TestHarness) {
        func check(_ condition: Bool, _ name: String, file: String = #file, line: Int = #line) {
            harness.check(condition, name, file: file, line: line)
        }
        func near(_ a: Double, _ b: Double, _ eps: Double = 0.0001) -> Bool { abs(a - b) < eps }

        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        let now = ISO8601DateFormatter().date(from: "2026-12-09T12:00:00Z")!

        // Claude Code: usage lines only, cache split, dedup by message id + request id, <synthetic> skipped.
        do {
            let lines = [
                #"{"type":"user","message":{"role":"user","content":"secret prompt"},"timestamp":"2026-12-09T10:00:00.000Z"}"#,
                #"{"type":"assistant","requestId":"req_1","timestamp":"2026-12-09T10:00:01.123Z","message":{"id":"msg_1","model":"claude-opus-5-5","usage":{"input_tokens":10,"output_tokens":200,"cache_creation_input_tokens":1000,"cache_read_input_tokens":5000,"cache_creation":{"ephemeral_5m_input_tokens":400,"ephemeral_1h_input_tokens":600}}}}"#,
                #"{"type":"assistant","requestId":"req_1","timestamp":"2026-12-09T10:00:02.000Z","message":{"id":"msg_1","model":"claude-opus-5-5","usage":{"input_tokens":10,"output_tokens":200,"cache_creation_input_tokens":1000,"cache_read_input_tokens":5000,"cache_creation":{"ephemeral_5m_input_tokens":400,"ephemeral_1h_input_tokens":600}}}}"#,
                #"{"type":"assistant","requestId":"req_2","timestamp":"2026-12-08T23:59:59Z","message":{"id":"msg_2","model":"claude-sonnet-5-5","usage":{"input_tokens":3,"output_tokens":7,"cache_creation_input_tokens":50,"cache_read_input_tokens":0}}}"#,
                #"{"type":"assistant","timestamp":"2026-12-09T10:00:03Z","message":{"model":"<synthetic>","usage":{"input_tokens":0,"output_tokens":0}}}"#,
                "not json at all \"usage\"",
            ]
            let records = TokenLogParser.parseClaudeCode(Data(lines.joined(separator: "\n").utf8), calendar: utc)
            check(records.count == 3, "ledger: Claude Code keeps usage lines, skips <synthetic> and bad lines")
            let first = records.first
            check(first?.counts == TokenCounts(input: 10, output: 200, cacheWrite5m: 400, cacheWrite1h: 600, cacheRead: 5000), "ledger: Claude Code cache write split 5m / 1h")
            check(first?.day == "2026-12-09" && first?.model == "claude-opus-5-5", "ledger: Claude Code day + model")
            check(records.last?.counts.cacheWrite5m == 50 && records.last?.day == "2026-12-08", "ledger: Claude Code without split counts all writes as 5m")
            let deduped = TokenLedger.dedupe(records)
            check(deduped.count == 2, "ledger: repeated request counted once")

            // A streamed reply: the first line carries the output so far, a later one the final count.
            func cc(_ out: Int, key: String?, day: String = "2026-12-09") -> TokenUsageRecord {
                TokenUsageRecord(day: day, source: .claudeCode, model: "claude-opus-5-5", counts: TokenCounts(input: 5, output: out, cacheRead: 100), dedupKey: key)
            }
            let streamed = TokenLedger.dedupe([cc(3, key: "cc:a:1"), cc(50, key: nil), cc(420, key: "cc:a:1"), cc(7, key: "cc:b:2"), cc(400, key: "cc:a:1"),
                                                  TokenUsageRecord(day: "2026-12-09", source: .claudeCode, model: "x", counts: TokenCounts())])
            check(streamed.map(\.counts.output) == [420, 50, 7], "ledger: repeats keep the fullest count, in the first one's place")
        }

        // Codex: model from turn_context, cached tokens taken out of input, repeated totals skipped.
        do {
            let lines = [
                #"{"timestamp":"2026-12-09T09:00:00Z","type":"turn_context","payload":{"model":"gpt-6.1-sol"}}"#,
                #"{"timestamp":"2026-12-09T09:00:05Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"total_tokens":1100},"last_token_usage":{"input_tokens":1000,"cached_input_tokens":800,"cache_write_input_tokens":0,"output_tokens":100,"reasoning_output_tokens":40,"total_tokens":1100}}}}"#,
                #"{"timestamp":"2026-12-09T09:00:06Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"total_tokens":1100},"last_token_usage":{"input_tokens":1000,"cached_input_tokens":800,"cache_write_input_tokens":0,"output_tokens":100,"reasoning_output_tokens":40,"total_tokens":1100}}}}"#,
                #"{"timestamp":"2026-12-09T09:00:07Z","type":"event_msg","payload":{"type":"token_count","info":null}}"#,
                #"{"timestamp":"2026-12-09T09:01:00Z","type":"turn_context","payload":{"model":"gpt-6-astra"}}"#,
                #"{"timestamp":"2026-12-09T09:01:05Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"total_tokens":1300},"last_token_usage":{"input_tokens":150,"cached_input_tokens":100,"cache_write_input_tokens":20,"output_tokens":50}}}}"#,
            ]
            let records = TokenLogParser.parseCodex(Data(lines.joined(separator: "\n").utf8), calendar: utc)
            check(records.count == 2, "ledger: Codex skips repeated totals and empty info")
            check(records.first?.counts == TokenCounts(input: 200, output: 100, cacheRead: 800) && records.first?.model == "gpt-6.1-sol", "ledger: Codex cached input split out")
            check(records.last?.counts == TokenCounts(input: 30, output: 50, cacheWrite5m: 20, cacheRead: 100) && records.last?.model == "gpt-6-astra", "ledger: Codex model follows turn_context")
        }

        // Antigravity: model carried to unnamed steps (backfilled before the first name), steps once.
        do {
            let lines = [
                #"{"step_index":1,"source":"USER","created_at":"2026-12-09T08:00:00Z","content":"hi"}"#,
                #"{"step_index":2,"source":"MODEL","created_at":"2026-12-09T08:00:01Z","input_tokens":5,"cache_read_tokens":100,"output_tokens":7}"#,
                #"{"step_index":3,"source":"MODEL","created_at":"2026-12-09T08:00:02Z","model":"gemini-4-hydrogen-medium","input_tokens":6,"cache_read_tokens":200,"output_tokens":8}"#,
                #"{"step_index":3,"source":"MODEL","created_at":"2026-12-09T08:00:02Z","model":"gemini-4-hydrogen-medium","input_tokens":6,"cache_read_tokens":200,"output_tokens":8}"#,
                #"{"step_index":4,"source":"MODEL","created_at":"2026-12-09T08:00:03Z","input_tokens":1,"cache_read_tokens":300,"output_tokens":2}"#,
                #"{"step_index":5,"source":"MODEL","created_at":"2026-12-09T08:00:04Z","model":"claude-sonnet-5-5-medium"}"#,
                #"{"step_index":6,"source":"MODEL","created_at":"2026-12-09T08:00:05Z","input_tokens":2,"cache_read_tokens":0,"output_tokens":3}"#,
            ]
            let records = TokenLogParser.parseAntigravity(Data(lines.joined(separator: "\n").utf8), calendar: utc)
            check(records.count == 4, "ledger: Antigravity counts each step once")
            check(records.map(\.model) == ["gemini-4-hydrogen-medium", "gemini-4-hydrogen-medium", "gemini-4-hydrogen-medium", "claude-sonnet-5-5-medium"], "ledger: Antigravity model backfill + carry-over")
            check(records.first?.counts == TokenCounts(input: 5, output: 7, cacheRead: 100), "ledger: Antigravity counts")
        }

        // Prices: longest prefix, digit boundary, suffixes, overrides, unpriced.
        do {
            check(TokenPricing.builtInPrice(for: "claude-opus-5-5")?.prefix == "claude-opus-5-5", "price: opus 5.5 beats opus 5")
            check(TokenPricing.builtInPrice(for: "claude-opus-5")?.prefix == "claude-opus-5", "price: opus 5")
            check(TokenPricing.builtInPrice(for: "Claude-Sonnet-5-5-medium")?.prefix == "claude-sonnet-5-5", "price: suffix + case")
            check(TokenPricing.builtInPrice(for: "claude-opus-4-1")?.prefix == "claude-opus-4", "price: opus 4.1 falls to opus 4")
            check(TokenPricing.builtInPrice(for: "claude-opus-50") == nil, "price: digit boundary")
            check(TokenPricing.builtInPrice(for: "gemini-4-hydrogen-tiered-high")?.prefix == "gemini-4-hydrogen", "price: gemini tier suffix")
            check(TokenPricing.builtInPrice(for: "gpt-6-luna") == nil, "price: unknown model unpriced")

            let opus = TokenPricing.builtInPrice(for: "claude-opus-5-5")!.price
            check(near(opus.cacheWrite5m, 5) && near(opus.cacheWrite1h, 8), "price: default cache write multipliers")
            let c = TokenCounts(input: 1_000_000, output: 1_000_000, cacheWrite5m: 1_000_000, cacheWrite1h: 1_000_000, cacheRead: 1_000_000)
            check(near(opus.cost(of: c), 4 + 20 + 5 + 8 + 0.2), "price: cost of every token type")

            var settings = TokenLedgerSettings()
            settings.setOverride(ModelPrice(input: 1, output: 1, cacheRead: 1), for: "GPT-6-Luna ")
            check(settings.price(for: "gpt-6-luna")?.input == 1, "price: override keyed by normalized model")
            settings.setOverride(opus, for: "claude-opus-5-5")
            check(settings.override(for: "claude-opus-5-5") == nil, "price: override equal to built-in is dropped")
            settings.setOverride(nil, for: "gpt-6-luna")
            check(settings.priceOverrides.isEmpty, "price: nil override resets")
        }

        // Summary: ranges, unpriced, sources, empty days, streak, peak, payback.
        do {
            func rec(_ day: String, _ source: TokenSource, _ model: String, _ input: Int, _ output: Int, read: Int = 0) -> TokenUsageRecord {
                TokenUsageRecord(day: day, source: source, model: model, counts: TokenCounts(input: input, output: output, cacheRead: read))
            }
            let records = [
                rec("2026-12-09", .claudeCode, "claude-opus-5-5", 1_000_000, 0),        // $4
                rec("2026-12-08", .codex, "gpt-6.1-sol", 0, 1_000_000),                // $10
                rec("2026-12-07", .antigravity, "mystery-model", 500, 500),            // unpriced
                rec("2026-11-30", .claudeCode, "claude-sonnet-5-5", 0, 100_000, read: 1_000_000), // $1.1
                rec("2026-12-10", .claudeCode, "claude-opus-5-5", 1, 1),               // future: ignored
            ]
            let settings = TokenLedgerSettings()
            let today = TokenLedger.summarize(records, range: .today, now: now, calendar: utc, settings: settings)
            check(today.requests == 1 && near(today.costUSD, 4), "summary: today")
            check(today.days.count == 1, "summary: today has one day row")

            let week = TokenLedger.summarize(records, range: .last7Days, now: now, calendar: utc, settings: settings)
            check(week.requests == 3 && near(week.costUSD, 14) && week.unpricedTokens == 1000, "summary: 7 days, unpriced kept apart")
            check(week.days.count == 7 && week.days.first?.day == "2026-12-03" && week.days.last?.day == "2026-12-09", "summary: 7 day rows incl. empty")
            check(week.bySource.map(\.source) == [.claudeCode, .codex, .antigravity], "summary: source order")
            check(week.byModel.first?.model == "gpt-6.1-sol" && week.byModel.last?.costUSD == nil, "summary: models by cost, unpriced last")
            check(week.peakDay?.day == "2026-12-08", "summary: peak day by cost")
            check(week.activeDays == 3, "summary: active days")

            let month = TokenLedger.summarize(records, range: .thisMonth, now: now, calendar: utc, settings: settings)
            check(month.requests == 3 && month.days.count == 9, "summary: this month")
            let all = TokenLedger.summarize(records, range: .all, now: now, calendar: utc, settings: settings)
            check(all.days.first?.day == "2026-11-30" && all.days.count == 10, "summary: all-time starts at first active day")

            check(TokenLedger.streak(activeDays: ["2026-12-09", "2026-12-08", "2026-12-07", "2026-12-05"], now: now, calendar: utc) == 3, "streak: ends today")
            check(TokenLedger.streak(activeDays: ["2026-12-08", "2026-12-07"], now: now, calendar: utc) == 2, "streak: today still empty")
            check(TokenLedger.streak(activeDays: ["2026-12-06"], now: now, calendar: utc) == 0, "streak: broken")

            // Yesterday / this week (Sunday-first in this calendar; 2026-12-09 is a Wednesday).
            let yesterday = TokenLedger.summarize(records, range: .yesterday, now: now, calendar: utc, settings: settings)
            check(yesterday.requests == 1 && near(yesterday.costUSD, 10) && yesterday.days.map(\.day) == ["2026-12-08"], "summary: yesterday only")
            let thisWeek = TokenLedger.summarize(records, range: .thisWeek, now: now, calendar: utc, settings: settings)
            check(thisWeek.requests == 3 && thisWeek.days.first?.day == "2026-12-06" && thisWeek.days.count == 4, "summary: this week from Sunday")
            check(week.topModel == "claude-opus-5-5", "summary: top model by tokens, ties by name")
            check(today.topModel == "claude-opus-5-5" && today.activeSeconds == 0, "summary: no times, no active time")

            var fees = TokenLedgerSettings()
            fees.setFee(2, for: .claudeCode)
            fees.setFee(-5, for: .codex)
            fees.setFee(20, for: .antigravity)
            check(fees.monthlyFees.count == 2, "fees: non-positive fee cleared")
            let payback = TokenLedger.payback(records, now: now, calendar: utc, settings: fees)
            check(payback.map(\.source) == [.claudeCode, .codex, .antigravity], "payback: rows with usage or a fee")
            check(payback.first.flatMap(\.multiple).map { near($0, 2) } == true, "payback: multiple")
            check(payback[1].multiple == nil && near(payback[2].apiCostUSD, 0), "payback: no fee / unpriced only")

            // Page appearance: follows the app unless pinned light or dark; saved with the fees.
            check(TokenLedgerSettings().appearance == .auto, "appearance: follows the app by default")
            check(LedgerAppearance.auto.isDark(appIsDark: true) && !LedgerAppearance.auto.isDark(appIsDark: false), "appearance: auto follows the app")
            check(!LedgerAppearance.light.isDark(appIsDark: true) && LedgerAppearance.dark.isDark(appIsDark: false), "appearance: light / dark pin it")
            var pinned = fees
            pinned.appearance = .light
            let pinnedRound = (try? JSONEncoder().encode(pinned)).flatMap { try? JSONDecoder().decode(TokenLedgerSettings.self, from: $0) }
            check(pinnedRound?.appearance == .light && pinnedRound?.monthlyFees == fees.monthlyFees, "appearance: saved with the other ledger settings")
            let olderFile = try? JSONDecoder().decode(TokenLedgerSettings.self, from: Data(#"{"monthlyFees":{"claudeCode":200},"appearance":"sepia"}"#.utf8))
            check(olderFile?.appearance == .auto && olderFile?.monthlyFees["claudeCode"] == 200, "appearance: an unknown value falls back to auto")
        }

        // Timed records: active time, live speed, daily totals, time decoding.
        do {
            check(TokenLedger.activeSeconds([0, 100, 250, 1000, 1200]) == 450, "active time: gaps over 5 min left out")
            check(TokenLedger.activeSeconds([]) == 0 && TokenLedger.activeSeconds([5]) == 0, "active time: nothing to add")

            let t = now.timeIntervalSince1970
            func timed(_ time: Double?, _ model: String, _ tokens: Int) -> TokenUsageRecord {
                TokenUsageRecord(day: "2026-12-09", source: .claudeCode, model: model, counts: TokenCounts(input: tokens, output: 0), time: time)
            }
            let records = [
                timed(t - 30, "claude-opus-5-5", 600),
                timed(t - 400, "claude-fable-5-2", 300),
                timed(t - 4000, "claude-opus-5-5", 999),   // older than the hour
                timed(nil, "claude-opus-5-5", 999),        // no time
                timed(t + 60, "claude-opus-5-5", 999),     // future
            ]
            let velocity = TokenLedger.velocity(records, now: now)
            check(velocity.perMinute.count == 60 && velocity.perMinute.reduce(0, +) == 900, "velocity: last hour by minute")
            check(velocity.perMinute.last == 600, "velocity: newest minute last")
            check(near(velocity.tokensPerSecond, 2) && velocity.models.map(\.model) == ["claude-opus-5-5"] && velocity.isActive, "velocity: last five minutes")
            check(!TokenLedger.velocity([], now: now).isActive, "velocity: idle")

            let summary = TokenLedger.summarize(Array(records.prefix(2)), range: .today, now: now, calendar: utc, settings: TokenLedgerSettings())
            check(summary.activeSeconds == 0, "summary: 370 s apart is two separate stretches")

            let daily = TokenLedger.dailyTotals([
                TokenUsageRecord(day: "2026-12-09", source: .claudeCode, model: "claude-opus-5-5", counts: TokenCounts(input: 1_000_000, output: 0)),
                TokenUsageRecord(day: "2026-12-09", source: .antigravity, model: "mystery-model", counts: TokenCounts(input: 5, output: 5)),
                TokenUsageRecord(day: "2026-12-01", source: .codex, model: "gpt-6.1-sol", counts: TokenCounts(input: 0, output: 1_000_000)),
            ], settings: TokenLedgerSettings())
            check(daily["2026-12-09"]?.tokens == 1_000_010 && near(daily["2026-12-09"]?.costUSD ?? 0, 4), "daily totals: tokens and cost, unpriced at zero")
            check(near(daily["2026-12-01"]?.costUSD ?? 0, 10) && daily.count == 2, "daily totals: per day")

            let encoded = try? JSONEncoder().encode(timed(t, "claude-opus-5-5", 1))
            let decoded = encoded.flatMap { try? JSONDecoder().decode(TokenUsageRecord.self, from: $0) }
            check(decoded?.time == t, "record: time round trips")
            let old = try? JSONDecoder().decode(TokenUsageRecord.self, from: Data(#"{"d":"2026-12-09","s":"codex","m":"gpt-6.1-sol","c":{"i":1,"o":2}}"#.utf8))
            check(old != nil && old?.time == nil, "record: older cache entries have no time")

            check(TokenLedgerFormatting.grouped(1_207_341_579) == "1,207,341,579" && TokenLedgerFormatting.grouped(0) == "0", "format: grouped")
            check(TokenLedgerFormatting.duration(32 * 3600 + 18 * 60) == "32h 18m" && TokenLedgerFormatting.duration(45 * 60) == "45m" && TokenLedgerFormatting.duration(-5) == "0m", "format: duration")

        }

        // Formatting
        do {
            check(TokenLedgerFormatting.tokens(999) == "999", "fmt: tokens small")
            check(TokenLedgerFormatting.tokens(12_340) == "12.3K", "fmt: tokens K")
            check(TokenLedgerFormatting.tokens(4_560_000) == "4.56M", "fmt: tokens M")
            check(TokenLedgerFormatting.tokens(1_450_000_000) == "1.45B", "fmt: tokens B")
            check(TokenLedgerFormatting.tokens(2_000_000) == "2M", "fmt: trailing zeros trimmed")
            check(TokenLedgerFormatting.usd(0.4) == "$0.40", "fmt: usd cents")
            check(TokenLedgerFormatting.usd(1234.5) == "$1,235", "fmt: usd thousands")
            check(TokenLedgerFormatting.usd(250_000) == "$250K", "fmt: usd large")
            check(TokenLedgerFormatting.multiple(3.44) == "3.4×" && TokenLedgerFormatting.multiple(12.4) == "12×", "fmt: multiple")
        }

        // Settings decoding stays lenient; counts decode with missing keys.
        do {
            let json = #"{"priceOverrides":{"x":{"input":-1,"output":"bad","cacheRead":0.5}},"monthlyFees":{"claudeCode":200,"codex":-3}}"#
            let s = try? JSONDecoder().decode(TokenLedgerSettings.self, from: Data(json.utf8))
            check(s?.priceOverrides["x"] == ModelPrice(input: 0, output: 0, cacheWrite5m: 0, cacheWrite1h: 0, cacheRead: 0.5), "settings: bad rates read as 0")
            check(s?.monthlyFees == ["claudeCode": 200], "settings: negative fee dropped")
            let broken = try? JSONDecoder().decode(TokenLedgerSettings.self, from: Data(#"{"priceOverrides":7}"#.utf8))
            check(broken == TokenLedgerSettings(), "settings: wrong types fall back to defaults")
            let counts = try? JSONDecoder().decode(TokenCounts.self, from: Data(#"{"i":3}"#.utf8))
            check(counts == TokenCounts(input: 3), "counts: missing keys read as 0")
        }

        // Scanner: reads all three layouts, reuses the cache, notices changed and removed files.
        do {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent("ledger-\(UUID().uuidString)")
            let fm = FileManager.default
            let claudeDir = root.appendingPathComponent("claude/proj/sub")
            let codexDir = root.appendingPathComponent("codex/2026/12/09")
            let agyDir = root.appendingPathComponent("brain/conv1/.system_generated/logs")
            for dir in [claudeDir, codexDir, agyDir] { try? fm.createDirectory(at: dir, withIntermediateDirectories: true) }
            let claudeFile = claudeDir.appendingPathComponent("a.jsonl")
            try? Data(#"{"requestId":"r","timestamp":"2026-12-09T01:00:00Z","message":{"id":"m","model":"claude-opus-5-5","usage":{"input_tokens":1,"output_tokens":2}}}"#.utf8).write(to: claudeFile)
            try? Data(#"{"timestamp":"2026-12-09T01:00:00Z","type":"event_msg","payload":{"type":"token_count","info":{"last_token_usage":{"input_tokens":5,"output_tokens":1}}}}"#.utf8).write(to: codexDir.appendingPathComponent("b.jsonl"))
            try? Data(#"{"step_index":1,"source":"MODEL","model":"gemini-4-neon-high","created_at":"2026-12-09T01:00:00Z","input_tokens":3,"output_tokens":4}"#.utf8).write(to: agyDir.appendingPathComponent("transcript.jsonl"))
            try? Data("ignored".utf8).write(to: agyDir.appendingPathComponent("transcript_full.jsonl"))

            let locations = TokenLogLocations(
                claudeProjects: root.appendingPathComponent("claude"),
                codexDirectories: [root.appendingPathComponent("codex"), root.appendingPathComponent("missing")],
                antigravityBrain: root.appendingPathComponent("brain")
            )
            let cacheURL = root.appendingPathComponent("cache.json")
            let first = TokenLedgerScanner(locations: locations, cacheURL: cacheURL).scan(calendar: utc)
            check(Set(first.map(\.source)) == Set(TokenSource.allCases) && first.count == 3, "scanner: all three sources")
            check(first.allSatisfy { $0.time != nil }, "scanner: records carry their time")
            check(fm.fileExists(atPath: cacheURL.path), "scanner: cache written")

            // A fresh scanner reads the cache; a changed file is re-parsed, a removed one dropped.
            try? Data((#"{"requestId":"r2","timestamp":"2026-12-09T02:00:00Z","message":{"id":"m2","model":"claude-opus-5-5","usage":{"input_tokens":9,"output_tokens":9}}}"# + "\n").utf8).write(to: claudeFile)
            try? fm.removeItem(at: codexDir.appendingPathComponent("b.jsonl"))
            let second = TokenLedgerScanner(locations: locations, cacheURL: cacheURL).scan(calendar: utc)
            check(second.count == 2 && second.contains { $0.dedupKey == "cc:m2:r2" } && !second.contains { $0.source == .codex }, "scanner: changed re-parsed, removed dropped")

            // Time zone change (travel): unchanged files come from the cache, but their days follow
            // the new zone. 01:00 / 02:00 UTC on Dec 9 is still Dec 8 in Vancouver.
            var vancouver = Calendar(identifier: .gregorian)
            vancouver.timeZone = TimeZone(identifier: "America/Vancouver")!
            let third = TokenLedgerScanner(locations: locations, cacheURL: cacheURL).scan(calendar: vancouver)
            check(third.count == 2 && third.allSatisfy { $0.day == "2026-12-08" }, "scanner: cached days follow a time zone change")
            let scanner = TokenLedgerScanner(locations: locations, cacheURL: cacheURL)
            _ = scanner.scan(calendar: vancouver)
            let back = scanner.scan(calendar: utc)
            check(back.count == 2 && back.allSatisfy { $0.day == "2026-12-09" }, "scanner: and back again on the same scanner")
            try? fm.removeItem(at: root)
        }

        // The page's totals are worked out once per change, not on every redraw.
        do {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("fi-ledger-memo-\(UUID().uuidString)")
            let empty = dir.appendingPathComponent("none")
            let store = MainActor.assumeIsolated {
                TokenLedgerStore(paths: PersistencePaths(baseDirectory: dir),
                                 locations: TokenLogLocations(claudeProjects: empty, codexDirectories: [empty], antigravityBrain: empty))
            }
            MainActor.assumeIsolated {
                let now = Date(timeIntervalSince1970: 1_800_000_000)
                var runs = 0
                _ = store.cached("k", now: now) { runs += 1; return 1 }
                _ = store.cached("k", now: now.addingTimeInterval(5)) { runs += 1; return 1 }
                check(runs == 1, "ledger memo: the same minute, records and settings reuse the total")
                _ = store.cached("k", now: now.addingTimeInterval(61)) { runs += 1; return 1 }
                check(runs == 2, "ledger memo: a new minute works it out again")
                var changed = store.settings
                changed.appearance = changed.appearance == .dark ? .light : .dark
                store.settings = changed
                _ = store.cached("k", now: now.addingTimeInterval(61)) { runs += 1; return 1 }
                check(runs == 3, "ledger memo: changed settings work it out again")
                check(store.cached("other", now: now.addingTimeInterval(61)) { "x" } == "x", "ledger memo: each key has its own value")
            }
            try? FileManager.default.removeItem(at: dir)
        }
    }
}
