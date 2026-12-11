import Foundation

/// How a fresh fetch result meets what is already on screen.
///
/// A failure that should pass (HTTP 429, a 5xx, offline, a timeout, a web page whose usage block
/// did not show in time) keeps the last good numbers on screen, marked with `refreshIssue`,
/// instead of replacing them with "Retry". A rate limit also backs off, so the next refreshes do
/// not keep the limit going. Only a definite sign-out (sign-in page, 401) is shown at once.
public enum UsageRefreshPolicy {
    /// The last good numbers are kept through failures for at most this long.
    public static let keepLastGoodFor: TimeInterval = 3 * 3600
    /// A web page that loads but never shows its usage block is retried this many times in a row
    /// before it is shown as needing a connect (it may really be signed out in a way the page
    /// does not make obvious).
    public static let unreadableAttemptsBeforeConnect = 3

    /// What went wrong when `snapshot` is a failure that may pass on its own, else nil.
    public static func passingIssue(of snapshot: AIUsageSnapshot) -> UsageErrorReason? {
        switch snapshot.state {
        case .error(let reason):
            return reason
        case .needsAuth(.museConnect), .needsAuth(.geminiConnect):
            // "Could not find the usage block", not a sign-in page.
            return .usageUnreadable
        default:
            return nil
        }
    }

    /// The `Retry-After` of a rate-limited result (nil inside when it gave none), or nil when
    /// `snapshot` is not rate-limited.
    public static func rateLimit(of snapshot: AIUsageSnapshot) -> Int?? {
        switch snapshot.state {
        case .error(.rateLimited(let retryAfter)): return .some(retryAfter)
        case .error(.http(status: 429)): return .some(nil)
        default: return nil
        }
    }

    /// What to show for `new`, given the last good snapshot and how many failures in a row (this
    /// one included) the platform has had.
    public static func displayed(
        new: AIUsageSnapshot,
        lastGood: AIUsageSnapshot?,
        consecutiveFailures: Int,
        now: Date = Date()
    ) -> AIUsageSnapshot {
        guard let issue = passingIssue(of: new) else { return new }
        let giveUp = issue == .usageUnreadable && consecutiveFailures >= unreadableAttemptsBeforeConnect
        if !giveUp, let lastGood, lastGood.state.isConnected,
           now.timeIntervalSince(lastGood.updatedAt) <= keepLastGoodFor {
            var kept = lastGood
            kept.refreshIssue = issue
            return kept
        }
        if issue == .usageUnreadable && !giveUp {
            // Nothing to keep yet (e.g. just launched and the page was slow): a plain Retry, not
            // a sign-in prompt.
            var retry = new
            retry.state = .error(.usageUnreadable)
            return retry
        }
        return new
    }

    /// How long to wait before asking a rate-limited service again, after `count` limits in a
    /// row: its `Retry-After` when longer, else 2, 4, 8, 16 … minutes, at most 30 minutes (and
    /// never more than an hour, whatever `Retry-After` says).
    public static func backoff(afterRateLimits count: Int, retryAfterSeconds: Int?) -> TimeInterval {
        let steps = Double(min(max(0, count - 1), 10))
        let exponential = min(1800, 120 * pow(2, steps))
        let asked = Double(max(0, retryAfterSeconds ?? 0))
        return min(3600, max(exponential, asked))
    }

    /// A `Retry-After` header: delta-seconds (`120`) or an HTTP date, as seconds from `now`.
    public static func retryAfterSeconds(header: String?, now: Date = Date()) -> Int? {
        guard let raw = header?.trimmingCharacters(in: .whitespaces), !raw.isEmpty else { return nil }
        if let seconds = Int(raw) { return max(0, seconds) }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "GMT")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        guard let date = formatter.date(from: raw) else { return nil }
        return max(0, Int(date.timeIntervalSince(now).rounded(.up)))
    }
}
