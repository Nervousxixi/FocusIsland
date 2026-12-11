import Foundation

/// ChatGPT (Codex) usage. Reads (never writes) the OAuth access token that the Codex CLI /
/// ChatGPT app already keeps in `~/.codex/auth.json` and sends it only to ChatGPT's usage
/// endpoint. That endpoint is not a documented public API and may change.
public struct ChatGPTUsageProvider: Sendable {
    private static let endpoint = URL(string: "https://chatgpt.com/backend-api/wham/usage")!
    private static var authFilePath: String { NSHomeDirectory() + "/.codex/auth.json" }

    public init() {}

    public func fetchUsage() async -> AIUsageSnapshot {
        guard let credentials = await loadCredentials() else {
            return AIUsageSnapshot(
                platform: .chatgpt,
                state: .needsAuth(.chatgptNotSignedIn),
                sourceName: "Codex Auth"
            )
        }

        var request = URLRequest(url: Self.endpoint)
        request.httpMethod = "GET"
        request.timeoutInterval = 12
        request.setValue("Bearer \(credentials.accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("FocusIsland/1.0", forHTTPHeaderField: "User-Agent")
        if let accountId = credentials.accountId {
            request.setValue(accountId, forHTTPHeaderField: "ChatGPT-Account-Id")
        }

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                return AIUsageSnapshot(platform: .chatgpt, state: .error(.invalidResponse), sourceName: "ChatGPT API")
            }
            if http.statusCode == 401 || http.statusCode == 403 {
                return AIUsageSnapshot(platform: .chatgpt, state: .needsAuth(.chatgptExpired), sourceName: "ChatGPT API")
            }
            guard (200..<300).contains(http.statusCode) else {
                if http.statusCode == 429 {
                    let retryAfter = UsageRefreshPolicy.retryAfterSeconds(header: http.value(forHTTPHeaderField: "Retry-After"))
                    return AIUsageSnapshot(platform: .chatgpt, state: .error(.rateLimited(retryAfterSeconds: retryAfter)), sourceName: "ChatGPT API")
                }
                return AIUsageSnapshot(platform: .chatgpt, state: .error(.http(status: http.statusCode)), sourceName: "ChatGPT API")
            }
            return try Self.parseUsageResponse(data)
        } catch {
            return AIUsageSnapshot(platform: .chatgpt, state: .error(.from(error)), sourceName: "ChatGPT API")
        }
    }

    /// Read-only: the file belongs to Codex / ChatGPT and is never created, refreshed or rewritten here.
    private func loadCredentials() async -> (accessToken: String, accountId: String?)? {
        await Task.detached { () -> (accessToken: String, accountId: String?)? in
            guard let data = FileManager.default.contents(atPath: Self.authFilePath) else { return nil }
            return Self.extractCredentials(fromAuthJSON: data)
        }.value
    }

    public static func extractCredentials(fromAuthJSON data: Data) -> (accessToken: String, accountId: String?)? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tokens = obj["tokens"] as? [String: Any],
              let token = tokens["access_token"] as? String, !token.isEmpty else {
            return nil
        }
        let accountId = (tokens["account_id"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        return (token, accountId)
    }

    public static func parseUsageResponse(_ data: Data, now: Date = Date()) throws -> AIUsageSnapshot {
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw NSError(domain: "ChatGPTUsage", code: 1, userInfo: [NSLocalizedDescriptionKey: "JSON 解析失败"])
        }

        let rateLimit = json["rate_limit"] as? [String: Any]
        func window(_ key: String) -> [String: Any]? {
            (rateLimit?[key] as? [String: Any]) ?? (json[key] as? [String: Any])
        }
        let primary = parseWindow(window("primary_window"), fallbackLabel: "5h")
        let secondary = parseWindow(window("secondary_window"), fallbackLabel: "7d")

        return AIUsageSnapshot(
            platform: .chatgpt,
            primaryWindow: primary,
            secondaryWindow: secondary,
            state: .connected,
            updatedAt: now,
            sourceName: "ChatGPT OAuth"
        )
    }

    private static func parseWindow(_ dict: [String: Any]?, fallbackLabel: String) -> UsageWindow? {
        guard let dict, let used = number(dict["used_percent"]) else { return nil }
        return UsageWindow(
            label: label(forWindowSeconds: number(dict["limit_window_seconds"]), fallback: fallbackLabel),
            usedPercent: used,
            resetsAt: resetDate(dict["reset_at"])
        )
    }

    /// A JSON number (`Double` or `Int`) as `Double`; strings are not numbers.
    private static func number(_ value: Any?) -> Double? {
        if let d = value as? Double { return d }
        if let i = value as? Int { return Double(i) }
        return nil
    }

    /// Unix epoch seconds or an ISO-8601 string; zero and negative epochs are ignored.
    private static func resetDate(_ value: Any?) -> Date? {
        if let str = value as? String { return DateParsing.parseISO8601(str) }
        guard let seconds = number(value), seconds > 0 else { return nil }
        return Date(timeIntervalSince1970: seconds)
    }

    /// `5h` for a window of about 18 000 s, `7d` for about 604 800 s (10% slack), else the fallback.
    private static func label(forWindowSeconds seconds: Double?, fallback: String) -> String {
        guard let seconds else { return fallback }
        if abs(seconds - 18_000) <= 1_800 { return "5h" }
        if abs(seconds - 604_800) <= 60_480 { return "7d" }
        return fallback
    }

    public var isChatGPTAppInstalled: Bool {
        Self.chatGPTAppPaths.contains { FileManager.default.fileExists(atPath: $0) }
    }

    /// Where the ChatGPT desktop app is looked for, system-wide first.
    public static var chatGPTAppPaths: [String] {
        ["/Applications/ChatGPT.app", NSHomeDirectory() + "/Applications/ChatGPT.app"]
    }
}
