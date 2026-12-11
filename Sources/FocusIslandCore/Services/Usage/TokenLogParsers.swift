import Foundation

/// Turns the local JSONL logs of Claude Code, Codex and Antigravity into `TokenUsageRecord`s.
///
/// Privacy: a line is decoded only when it carries a usage marker, and only model names,
/// timestamps, request ids and token counts are read from it. Prompts, replies and tool output are
/// never kept.
public enum TokenLogParser {
    // MARK: Claude Code — ~/.claude/projects/**/*.jsonl

    /// Assistant lines carry `message.usage`. A streamed reply repeats the same usage on several
    /// lines, and resumed sessions copy earlier lines, so each record gets a dedup key.
    public static func parseClaudeCode(_ data: Data, calendar: Calendar) -> [TokenUsageRecord] {
        var records: [TokenUsageRecord] = []
        forEachJSONLine(in: data, containing: needleUsage) { object in
            guard let message = object["message"] as? [String: Any],
                  let usage = message["usage"] as? [String: Any],
                  let date = parseDate(object["timestamp"])
            else { return }
            let day = TokenLedger.dayKey(date, calendar: calendar)
            let model = (message["model"] as? String) ?? "claude"
            guard model != "<synthetic>" else { return }

            let created = int(usage["cache_creation_input_tokens"])
            var write5m = created
            var write1h = 0
            if let split = usage["cache_creation"] as? [String: Any] {
                let five = int(split["ephemeral_5m_input_tokens"])
                let hour = int(split["ephemeral_1h_input_tokens"])
                if five + hour > 0 {
                    write5m = five
                    write1h = hour
                }
            }
            let counts = TokenCounts(
                input: int(usage["input_tokens"]),
                output: int(usage["output_tokens"]),
                cacheWrite5m: write5m,
                cacheWrite1h: write1h,
                cacheRead: int(usage["cache_read_input_tokens"])
            )
            let messageID = message["id"] as? String
            let requestID = object["requestId"] as? String
            let key: String? = (messageID == nil && requestID == nil)
                ? nil
                : "cc:\(messageID ?? "-"):\(requestID ?? "-")"
            records.append(TokenUsageRecord(day: day, source: .claudeCode, model: model, counts: counts, dedupKey: key, time: date.timeIntervalSince1970))
        }
        return records
    }

    // MARK: Codex — ~/.codex/sessions/**/*.jsonl, ~/.codex/archived_sessions/**/*.jsonl

    /// `token_count` events carry the last turn's usage; the model comes from the latest
    /// `turn_context`. An event whose running total did not move is a repeat and is skipped.
    /// OpenAI counts cached tokens inside `input_tokens` and reasoning inside `output_tokens`.
    public static func parseCodex(_ data: Data, calendar: Calendar) -> [TokenUsageRecord] {
        var records: [TokenUsageRecord] = []
        var model = "gpt"
        var lastTotal: [String: Int]?
        forEachJSONLine(in: data, containingAny: [needleTokenCount, needleTurnContext]) { object in
            guard let payload = object["payload"] as? [String: Any] else { return }
            if (object["type"] as? String) == "turn_context" {
                if let m = payload["model"] as? String, !m.isEmpty { model = m }
                return
            }
            guard (payload["type"] as? String) == "token_count",
                  let info = payload["info"] as? [String: Any],
                  let last = info["last_token_usage"] as? [String: Any],
                  let date = parseDate(object["timestamp"])
            else { return }
            let day = TokenLedger.dayKey(date, calendar: calendar)
            if let total = info["total_token_usage"] as? [String: Any] {
                let snapshot = total.mapValues { int($0) }
                if snapshot == lastTotal { return }
                lastTotal = snapshot
            }
            let input = int(last["input_tokens"])
            let cached = int(last["cached_input_tokens"])
            let written = int(last["cache_write_input_tokens"])
            let counts = TokenCounts(
                input: max(0, input - cached - written),
                output: int(last["output_tokens"]),
                cacheWrite5m: written,
                cacheRead: cached
            )
            records.append(TokenUsageRecord(day: day, source: .codex, model: model, counts: counts, time: date.timeIntervalSince1970))
        }
        return records
    }

    // MARK: Antigravity — ~/.gemini/antigravity/brain/*/.system_generated/logs/transcript.jsonl

    /// `MODEL` steps carry `input_tokens` (uncached), `cache_read_tokens` and `output_tokens`.
    /// Many steps leave `model` out; they belong to the model named nearest before them (or the
    /// first one named in the file). A step logged twice (same `step_index`) counts once.
    public static func parseAntigravity(_ data: Data, calendar: Calendar) -> [TokenUsageRecord] {
        var records: [TokenUsageRecord] = []
        var unnamed: [Int] = []
        var model: String?
        var seenSteps = Set<Int>()
        forEachJSONLine(in: data, containing: needleModelSource) { object in
            guard (object["source"] as? String) == "MODEL" else { return }
            if let m = object["model"] as? String, !m.isEmpty {
                if model == nil {
                    for index in unnamed { records[index].model = m }
                    unnamed.removeAll()
                }
                model = m
            }
            guard object["input_tokens"] != nil || object["output_tokens"] != nil,
                  let date = parseDate(object["created_at"])
            else { return }
            let day = TokenLedger.dayKey(date, calendar: calendar)
            if let step = object["step_index"] as? Int, !seenSteps.insert(step).inserted { return }
            let counts = TokenCounts(
                input: int(object["input_tokens"]),
                output: int(object["output_tokens"]),
                cacheRead: int(object["cache_read_tokens"])
            )
            if model == nil { unnamed.append(records.count) }
            records.append(TokenUsageRecord(day: day, source: .antigravity, model: model ?? "gemini", counts: counts, time: date.timeIntervalSince1970))
        }
        return records
    }

    // MARK: - Helpers

    private static let needleUsage = Data("\"usage\"".utf8)
    private static let needleTokenCount = Data("\"token_count\"".utf8)
    private static let needleTurnContext = Data("\"turn_context\"".utf8)
    private static let needleModelSource = Data("\"MODEL\"".utf8)

    static func forEachJSONLine(in data: Data, containing needle: Data, _ body: ([String: Any]) -> Void) {
        forEachJSONLine(in: data, containingAny: [needle], body)
    }

    /// Splits on newlines and decodes only lines holding one of `needles`, which skips the bulk of
    /// a transcript (prompts, tool output) without parsing it.
    static func forEachJSONLine(in data: Data, containingAny needles: [Data], _ body: ([String: Any]) -> Void) {
        var start = data.startIndex
        let end = data.endIndex
        while start < end {
            let newline = data[start..<end].firstIndex(of: 0x0A) ?? end
            if newline > start {
                let line = data[start..<newline]
                if needles.contains(where: { line.range(of: $0) != nil }),
                   let object = (try? JSONSerialization.jsonObject(with: Data(line))) as? [String: Any] {
                    body(object)
                }
            }
            start = newline < end ? data.index(after: newline) : end
        }
    }

    static func int(_ value: Any?) -> Int {
        switch value {
        case let n as Int: return max(0, n)
        case let n as Double where n.isFinite: return max(0, Int(n))
        case let n as NSNumber: return max(0, n.intValue)
        case let s as String: return max(0, Int(s) ?? 0)
        default: return 0
        }
    }

    private static let isoFractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    private static let isoPlain: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    static func parseDate(_ value: Any?) -> Date? {
        switch value {
        case let s as String:
            return isoFractional.date(from: s) ?? isoPlain.date(from: s)
        case let n as Double where n.isFinite:
            // Epoch seconds, or milliseconds when too large to be seconds.
            return Date(timeIntervalSince1970: n > 100_000_000_000 ? n / 1000 : n)
        case let n as Int:
            let d = Double(n)
            return Date(timeIntervalSince1970: d > 100_000_000_000 ? d / 1000 : d)
        default:
            return nil
        }
    }

    static func day(from value: Any?, calendar: Calendar) -> String? {
        parseDate(value).map { TokenLedger.dayKey($0, calendar: calendar) }
    }
}

// MARK: - Locations and scanning

/// Where each tool writes its logs. Defaults to the current user's home folder.
public struct TokenLogLocations: Sendable {
    public var claudeProjects: URL
    public var codexDirectories: [URL]
    public var antigravityBrain: URL

    public init(claudeProjects: URL, codexDirectories: [URL], antigravityBrain: URL) {
        self.claudeProjects = claudeProjects
        self.codexDirectories = codexDirectories
        self.antigravityBrain = antigravityBrain
    }

    public static func standard(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> TokenLogLocations {
        TokenLogLocations(
            claudeProjects: home.appendingPathComponent(".claude/projects", isDirectory: true),
            codexDirectories: [
                home.appendingPathComponent(".codex/sessions", isDirectory: true),
                home.appendingPathComponent(".codex/archived_sessions", isDirectory: true),
            ],
            antigravityBrain: home.appendingPathComponent(".gemini/antigravity/brain", isDirectory: true)
        )
    }
}

/// Reads every log, re-parsing only files whose size or modification time changed since the last
/// scan. The per-file results are kept on disk (`token_ledger_cache.json`), so a relaunch does not
/// re-read hundreds of megabytes. Not thread-safe: run one `scan()` at a time.
public final class TokenLedgerScanner: @unchecked Sendable {
    struct CachedFile: Codable {
        var source: TokenSource
        var modified: Double
        var size: Int
        var records: [TokenUsageRecord]
    }

    struct CacheFile: Codable {
        var version: Int
        var files: [String: CachedFile]
        /// The time zone the records' day keys were worked out in (nil in older caches).
        var timeZone: String?
    }

    /// 2: records carry their time.
    static let cacheVersion = 2

    private let locations: TokenLogLocations
    private let cacheURL: URL?
    private var cache: [String: CachedFile]?
    private var cacheTimeZone: String?

    public init(locations: TokenLogLocations, cacheURL: URL?) {
        self.locations = locations
        self.cacheURL = cacheURL
    }

    /// Every record from every log, not yet deduplicated.
    public func scan(calendar: Calendar = .current) -> [TokenUsageRecord] {
        var known = cache ?? loadCache()
        var next: [String: CachedFile] = [:]
        var changed = false

        // Day keys are local days. After a time zone change (travel), records kept from files that
        // did not change still carried the old zone's days; they are re-dated from their own time.
        let zone = calendar.timeZone.identifier
        if cacheTimeZone != zone {
            if !known.isEmpty {
                known = known.mapValues { Self.redated($0, calendar: calendar) }
                changed = true
            }
            cacheTimeZone = zone
        }

        for (url, source) in logFiles() {
            let path = url.path
            guard let attributes = try? FileManager.default.attributesOfItem(atPath: path) else { continue }
            let size = (attributes[.size] as? NSNumber)?.intValue ?? 0
            let modified = (attributes[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
            if let entry = known[path], entry.size == size, entry.modified == modified, entry.source == source {
                next[path] = entry
                continue
            }
            // One autorelease pool per file: JSONSerialization's objects are otherwise only freed
            // when the whole scan ends (2 GB of logs peaked at 1.5 GB of memory; 26 MB with this).
            let records: [TokenUsageRecord]? = autoreleasepool {
                guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
                switch source {
                case .claudeCode: return TokenLogParser.parseClaudeCode(data, calendar: calendar)
                case .codex: return TokenLogParser.parseCodex(data, calendar: calendar)
                case .antigravity: return TokenLogParser.parseAntigravity(data, calendar: calendar)
                }
            }
            guard let records else { continue }
            next[path] = CachedFile(source: source, modified: modified, size: size, records: records.filter { !$0.counts.isZero })
            changed = true
        }
        if next.count != known.count { changed = true }
        known = next
        cache = known
        if changed, let cacheURL {
            let snapshot = CacheFile(version: Self.cacheVersion, files: known, timeZone: cacheTimeZone)
            autoreleasepool { _ = JSONFileStore.save(snapshot, to: cacheURL) }
        }
        return known.keys.sorted().flatMap { known[$0]?.records ?? [] }
    }

    /// The file's records with their day keys worked out again in `calendar` (records without a
    /// time keep theirs).
    static func redated(_ file: CachedFile, calendar: Calendar) -> CachedFile {
        var copy = file
        for index in copy.records.indices {
            guard let time = copy.records[index].time, time.isFinite else { continue }
            copy.records[index].day = TokenLedger.dayKey(Date(timeIntervalSince1970: time), calendar: calendar)
        }
        return copy
    }

    private func loadCache() -> [String: CachedFile] {
        let decoded: CacheFile? = autoreleasepool {
            guard let cacheURL, let data = try? Data(contentsOf: cacheURL) else { return nil }
            return try? JSONDecoder().decode(CacheFile.self, from: data)
        }
        guard let file = decoded, file.version == Self.cacheVersion else { return [:] }
        // Unknown (older cache): treated as a different zone, so the days are worked out once.
        cacheTimeZone = file.timeZone
        return file.files
    }

    func logFiles() -> [(URL, TokenSource)] {
        var result: [(URL, TokenSource)] = []
        result += jsonlFiles(under: locations.claudeProjects).map { ($0, .claudeCode) }
        for dir in locations.codexDirectories {
            result += jsonlFiles(under: dir).map { ($0, .codex) }
        }
        let fm = FileManager.default
        if let conversations = try? fm.contentsOfDirectory(at: locations.antigravityBrain, includingPropertiesForKeys: nil) {
            for dir in conversations {
                let transcript = dir.appendingPathComponent(".system_generated/logs/transcript.jsonl")
                if fm.fileExists(atPath: transcript.path) {
                    result.append((transcript, .antigravity))
                }
            }
        }
        return result
    }

    private func jsonlFiles(under root: URL) -> [URL] {
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsPackageDescendants]
        ) else { return [] }
        var files: [URL] = []
        for case let url as URL in enumerator where url.pathExtension == "jsonl" {
            files.append(url)
        }
        return files
    }
}
