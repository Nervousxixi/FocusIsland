import Foundation

/// Token Ledger state for the settings page: the deduplicated records from the local logs, and
/// the rates and subscription fees the user entered. Scans run off the main thread, one at a time.
@MainActor
public final class TokenLedgerStore: ObservableObject {
    @Published public private(set) var records: [TokenUsageRecord] = []
    @Published public private(set) var isScanning = false
    @Published public private(set) var lastScan: Date?
    @Published public var settings: TokenLedgerSettings {
        didSet {
            guard settings != oldValue else { return }
            JSONFileStore.save(settings, to: settingsURL)
        }
    }

    private let scanner: TokenLedgerScanner
    private let settingsURL: URL

    public init(paths: PersistencePaths = PersistencePaths(), locations: TokenLogLocations = .standard()) {
        settingsURL = paths.tokenLedgerSettingsURL
        scanner = TokenLedgerScanner(locations: locations, cacheURL: paths.tokenLedgerCacheURL)
        settings = JSONFileStore.load(TokenLedgerSettings.self, from: paths.tokenLedgerSettingsURL).value ?? TokenLedgerSettings()
    }

    /// Re-reads the logs unless a scan is already running.
    public func refresh() {
        guard !isScanning else { return }
        isScanning = true
        let scanner = self.scanner
        Task.detached(priority: .utility) { [weak self] in
            let records = TokenLedger.dedupe(scanner.scan(calendar: .current))
            await self?.finishScan(records)
        }
    }

    /// Scans when nothing was read yet or the last scan is older than `maxAge` seconds.
    public func refreshIfStale(maxAge: TimeInterval = 60) {
        guard let lastScan, Date().timeIntervalSince(lastScan) < maxAge else {
            refresh()
            return
        }
    }

    private func finishScan(_ records: [TokenUsageRecord]) {
        // A rescan that found nothing new leaves `records` alone, so the page is not redrawn (and
        // its totals not redone) every 20 seconds for nothing.
        if records != self.records {
            self.records = records
            recordsRevision += 1
        }
        lastScan = Date()
        isScanning = false
    }

    // MARK: - Derived totals, computed once per change

    /// Bumped whenever `records` changes.
    public private(set) var recordsRevision = 0
    private var memo: [String: Any] = [:]
    private var memoStamp: (revision: Int, settings: TokenLedgerSettings, minute: Int)?

    /// `compute()` once for `key` until the records, the settings or the minute change. The page
    /// redraws on every hover and animation frame; each total passes over every record (over
    /// 10,000 of them), so redoing them all per frame made the page stutter.
    public func cached<T>(_ key: String, now: Date = Date(), _ compute: () -> T) -> T {
        let minute = Int(now.timeIntervalSince1970 / 60)
        if let stamp = memoStamp,
           stamp.revision == recordsRevision, stamp.minute == minute, stamp.settings == settings {
            if let hit = memo[key] as? T { return hit }
        } else {
            memo.removeAll(keepingCapacity: true)
            memoStamp = (recordsRevision, settings, minute)
        }
        let value = compute()
        memo[key] = value
        return value
    }

    public func summary(range: TokenLedgerRange, now: Date = Date(), calendar: Calendar = .current) -> TokenLedgerSummary {
        cached("summary-\(range)", now: now) {
            TokenLedger.summarize(records, range: range, now: now, calendar: calendar, settings: settings)
        }
    }

    public func velocity(now: Date = Date()) -> TokenVelocity {
        cached("velocity", now: now) { TokenLedger.velocity(records, now: now) }
    }

    public func dailyTotals(now: Date = Date()) -> [String: (tokens: Int, costUSD: Double)] {
        cached("daily", now: now) { TokenLedger.dailyTotals(records, settings: settings) }
    }

    public func payback(now: Date = Date(), calendar: Calendar = .current) -> [TokenPaybackRow] {
        cached("payback", now: now) { TokenLedger.payback(records, now: now, calendar: calendar, settings: settings) }
    }

    public func modelNames(now: Date = Date()) -> [String] {
        cached("models", now: now) { Array(Set(records.map(\.model))).sorted() }
    }
}
