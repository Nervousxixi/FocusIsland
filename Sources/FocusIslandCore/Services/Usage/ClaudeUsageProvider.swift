import Foundation

/// Claude usage. Reads (never writes) the OAuth access token that Claude Code already keeps in the
/// login keychain (service "Claude Code-credentials", via `KeychainHelper`) and sends it only to
/// Anthropic's usage endpoint. That endpoint is not a documented public API and may change.
public struct ClaudeUsageProvider: Sendable {
    private static let endpoint = URL(string: "https://api.anthropic.com/api/oauth/usage")!
    private static let claudeCodeService = "Claude Code-credentials"

    public init() {}

    public func fetchUsage() async -> AIUsageSnapshot {
        guard let token = await loadClaudeOAuthToken() else {
            return AIUsageSnapshot(
                platform: .claude,
                state: .needsAuth(.claudeNotSignedIn),
                sourceName: "Keychain"
            )
        }

        var request = URLRequest(url: Self.endpoint)
        request.httpMethod = "GET"
        request.timeoutInterval = 12
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                return AIUsageSnapshot(platform: .claude, state: .error(.invalidResponse), sourceName: "OAuth API")
            }
            if http.statusCode == 401 || http.statusCode == 403 {
                return AIUsageSnapshot(platform: .claude, state: .needsAuth(.claudeExpired), sourceName: "OAuth API")
            }
            if http.statusCode == 429 {
                // Shared with Claude Code itself (same account token), so the limit is often hit
                // by the CLI rather than by us: `UsageCoordinator` backs off and keeps the last numbers.
                let retryAfter = UsageRefreshPolicy.retryAfterSeconds(header: http.value(forHTTPHeaderField: "Retry-After"))
                return AIUsageSnapshot(platform: .claude, state: .error(.rateLimited(retryAfterSeconds: retryAfter)), sourceName: "OAuth API")
            }
            guard (200..<300).contains(http.statusCode) else {
                return AIUsageSnapshot(platform: .claude, state: .error(.http(status: http.statusCode)), sourceName: "OAuth API")
            }
            return try Self.parseUsageResponse(data)
        } catch {
            return AIUsageSnapshot(platform: .claude, state: .error(.from(error)), sourceName: "OAuth API")
        }
    }

    private func loadClaudeOAuthToken() async -> String? {
        await Task.detached {
            if let data = KeychainHelper.load(service: Self.claudeCodeService),
               let token = Self.extractToken(fromCredentialsJSON: data) {
                return token
            }
            return nil
        }.value
    }

    public static func extractToken(fromCredentialsJSON data: Data) -> String? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if let oauth = obj["claudeAiOauth"] as? [String: Any],
           let token = oauth["accessToken"] as? String, !token.isEmpty {
            return token
        }
        if let token = obj["accessToken"] as? String, !token.isEmpty {
            return token
        }
        return nil
    }

    public static func parseUsageResponse(_ data: Data, now: Date = Date()) throws -> AIUsageSnapshot {
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw NSError(domain: "ClaudeUsage", code: 1, userInfo: [NSLocalizedDescriptionKey: "JSON 解析失败"])
        }

        let fiveHour = parseWindow(json["five_hour"] as? [String: Any], label: "5h")
        let sevenDay = parseWindow(json["seven_day"] as? [String: Any], label: "7d")

        return AIUsageSnapshot(
            platform: .claude,
            primaryWindow: fiveHour,
            secondaryWindow: sevenDay,
            state: .connected,
            updatedAt: now,
            sourceName: "Claude OAuth"
        )
    }

    private static func parseWindow(_ dict: [String: Any]?, label: String) -> UsageWindow? {
        guard let dict else { return nil }
        guard let util = dict["utilization"] as? Double ?? (dict["utilization"] as? Int).map(Double.init) else {
            return nil
        }
        let resetsAt = (dict["resets_at"] as? String).flatMap(DateParsing.parseISO8601)
        return UsageWindow(label: label, usedPercent: util, resetsAt: resetsAt)
    }
}

enum DateParsing {
    // ISO8601DateFormatter is thread-safe; building one per call was the expensive part.
    private static let fractionalFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    private static let plainFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    static func parseISO8601(_ str: String) -> Date? {
        fractionalFormatter.date(from: str) ?? plainFormatter.date(from: str)
    }

    /// Structured so the view can phrase "due now" on its own instead of wrapping a finished
    /// sentence in "resets in …" (which produced 「即将重置 后重置」 and "resets in 即将重置").
    static func formatRelativeReset(_ date: Date?, now: Date = Date()) -> ResetCountdown? {
        guard let date else { return nil }
        let diff = max(0, Int(date.timeIntervalSince(now)))
        if diff == 0 { return .soon }
        let days = diff / 86400
        let hours = (diff % 86400) / 3600
        let mins = (diff % 3600) / 60
        if days > 0 {
            return .remaining("\(days)d\(hours)h")
        }
        if hours > 0 {
            return .remaining("\(hours)h\(mins)m")
        }
        return .remaining("\(max(1, mins))m")
    }
}
