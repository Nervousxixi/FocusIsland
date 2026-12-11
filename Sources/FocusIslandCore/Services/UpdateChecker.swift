import Foundation

/// A release version like `1.1.2` (an optional leading "v" is ignored). Only plain numeric versions are
/// understood: a tag with a pre-release suffix such as `1.2.0-beta` is rejected, so it can never be
/// offered as "the newer version".
public struct SemanticVersion: Comparable, Equatable, Sendable, CustomStringConvertible {
    public let major: Int
    public let minor: Int
    public let patch: Int

    public init(major: Int, minor: Int, patch: Int) {
        self.major = major
        self.minor = minor
        self.patch = patch
    }

    public init?(_ string: String) {
        var text = string.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("v") || text.hasPrefix("V") { text.removeFirst() }
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...3).contains(parts.count),
              parts.allSatisfy({ !$0.isEmpty && $0.count <= 6 && $0.allSatisfy { $0.isASCII && $0.isNumber } })
        else { return nil }
        let numbers = parts.compactMap { Int($0) }
        guard numbers.count == parts.count else { return nil }
        self.init(major: numbers[0], minor: numbers.count > 1 ? numbers[1] : 0, patch: numbers.count > 2 ? numbers[2] : 0)
    }

    public static func < (lhs: SemanticVersion, rhs: SemanticVersion) -> Bool {
        (lhs.major, lhs.minor, lhs.patch) < (rhs.major, rhs.minor, rhs.patch)
    }

    public var description: String { "\(major).\(minor).\(patch)" }
}

/// A newer release found on GitHub.
public struct UpdateInfo: Equatable, Sendable {
    /// Plain `X.Y.Z` (no "v").
    public let version: String
    /// The release page, always an https://github.com/ URL.
    public let url: URL

    public init(version: String, url: URL) {
        self.version = version
        self.url = url
    }
}

/// The pure rules of the update check, kept apart from the network and the UI so they can be tested.
public enum UpdateCheckPolicy {
    /// The only place the app talks to: the latest published (non-draft, non-pre-release) release.
    public static let latestReleaseURL = URL(string: "https://api.github.com/repos/Nervousxixi/Tokenisle/releases/latest")!
    /// A successful check is repeated at most once per day.
    public static let successInterval: TimeInterval = 24 * 60 * 60
    /// After a failed attempt (offline, rate limit) wait this long before trying again.
    public static let retryInterval: TimeInterval = 60 * 60

    public static let disableEnvironmentName = "TOKENISLE_UPDATE_CHECK"
    public static let fakeVersionEnvironmentName = "TOKENISLE_UPDATE_FAKE_VERSION"

    /// `TOKENISLE_UPDATE_CHECK=0` (or false / no / off) switches the automatic check off, e.g. for tests.
    public static func isDisabled(environment: [String: String]) -> Bool {
        let raw = (environment[disableEnvironmentName] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return ["0", "false", "no", "off"].contains(raw)
    }

    /// `TOKENISLE_UPDATE_FAKE_VERSION=1.0.0` makes the app compare against that version instead of its
    /// own, to see the "update available" state without releasing anything.
    public static func currentVersion(bundleVersion: String, environment: [String: String]) -> String {
        if let fake = environment[fakeVersionEnvironmentName]?.trimmingCharacters(in: .whitespacesAndNewlines),
           SemanticVersion(fake) != nil {
            return fake
        }
        return bundleVersion
    }

    /// True when a check is due: the last success is a day old (or there is none) and the last
    /// attempt, successful or not, is at least `retryInterval` old. A clock set back counts as due.
    public static func shouldCheck(lastSuccess: Date?, lastAttempt: Date?, now: Date) -> Bool {
        if let lastAttempt, lastAttempt <= now, now.timeIntervalSince(lastAttempt) < retryInterval { return false }
        guard let lastSuccess, lastSuccess <= now else { return true }
        return now.timeIntervalSince(lastSuccess) >= successInterval
    }

    /// The newer release, or nil when `latestTag` is not newer than `current` or either is not a version.
    public static func newerRelease(current: String, latestTag: String, url: URL) -> UpdateInfo? {
        guard let cur = SemanticVersion(current), let latest = SemanticVersion(latestTag), latest > cur,
              isTrustedReleaseURL(url)
        else { return nil }
        return UpdateInfo(version: latest.description, url: url)
    }

    /// Only a GitHub page is ever opened from the update item.
    public static func isTrustedReleaseURL(_ url: URL) -> Bool {
        url.scheme == "https" && url.host?.lowercased() == "github.com"
    }

    public struct Release: Equatable, Sendable {
        public let tag: String
        public let url: URL
    }

    /// `tag_name` and `html_url` of GitHub's "latest release" answer; drafts and pre-releases are ignored.
    public static func parseRelease(_ data: Data) -> Release? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tag = object["tag_name"] as? String,
              let page = object["html_url"] as? String, let url = URL(string: page)
        else { return nil }
        if (object["draft"] as? Bool) == true || (object["prerelease"] as? Bool) == true { return nil }
        return Release(tag: tag, url: url)
    }
}

/// What a manual "Check for Updates…" found.
public enum UpdateCheckResult: Equatable, Sendable {
    case updateAvailable(UpdateInfo)
    case upToDate
    case failed
}

/// Lightweight update check (no framework): asks GitHub for the latest release at launch and then
/// at most once a day, and remembers the newest version it has seen. It sends nothing but the
/// request itself (a User-Agent with the app's version, no account, no identifiers) and fails silently.
@MainActor
public final class UpdateChecker: ObservableObject {
    /// Set while a newer release than the running version is known.
    @Published public private(set) var available: UpdateInfo?

    private let defaults: UserDefaults
    private let environment: [String: String]
    private let bundleVersion: String
    private let now: () -> Date
    private let fetch: @Sendable (URL, String) async throws -> Data
    private var isChecking = false

    static let lastSuccessKey = "Tokenisle.update.lastSuccess"
    static let lastAttemptKey = "Tokenisle.update.lastAttempt"
    static let latestTagKey = "Tokenisle.update.latestTag"
    static let latestURLKey = "Tokenisle.update.latestURL"

    public init(
        defaults: UserDefaults = .standard,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        bundleVersion: String = AppVersion.current,
        now: @escaping () -> Date = Date.init,
        fetch: @escaping @Sendable (URL, String) async throws -> Data = UpdateChecker.fetchFromNetwork
    ) {
        self.defaults = defaults
        self.environment = environment
        self.bundleVersion = bundleVersion
        self.now = now
        self.fetch = fetch
        refreshAvailableFromCache()
    }

    public var currentVersion: String {
        UpdateCheckPolicy.currentVersion(bundleVersion: bundleVersion, environment: environment)
    }

    /// Automatic check: does nothing when switched off (setting or environment) or not due yet.
    public func checkIfDue(enabled: Bool) async {
        guard enabled, !UpdateCheckPolicy.isDisabled(environment: environment) else { return }
        let due = UpdateCheckPolicy.shouldCheck(
            lastSuccess: defaults.object(forKey: Self.lastSuccessKey) as? Date,
            lastAttempt: defaults.object(forKey: Self.lastAttemptKey) as? Date,
            now: now()
        )
        guard due else { return }
        _ = await performCheck()
    }

    /// Manual check from the menu: ignores the throttle and the setting, but not the environment switch.
    public func checkNow() async -> UpdateCheckResult {
        guard !UpdateCheckPolicy.isDisabled(environment: environment) else { return .failed }
        return await performCheck()
    }

    private func performCheck() async -> UpdateCheckResult {
        guard !isChecking else { return .failed }
        isChecking = true
        defer { isChecking = false }
        defaults.set(now(), forKey: Self.lastAttemptKey)
        do {
            let data = try await fetch(UpdateCheckPolicy.latestReleaseURL, "Tokenisle/\(bundleVersion)")
            guard let release = UpdateCheckPolicy.parseRelease(data), SemanticVersion(release.tag) != nil,
                  UpdateCheckPolicy.isTrustedReleaseURL(release.url)
            else { return .failed }
            defaults.set(now(), forKey: Self.lastSuccessKey)
            defaults.set(release.tag, forKey: Self.latestTagKey)
            defaults.set(release.url.absoluteString, forKey: Self.latestURLKey)
            refreshAvailableFromCache()
            if let info = available { return .updateAvailable(info) }
            return .upToDate
        } catch {
            return .failed
        }
    }

    /// The newest release seen so far (kept across launches) compared with the running version.
    private func refreshAvailableFromCache() {
        guard let tag = defaults.string(forKey: Self.latestTagKey),
              let page = defaults.string(forKey: Self.latestURLKey), let url = URL(string: page)
        else {
            available = nil
            return
        }
        available = UpdateCheckPolicy.newerRelease(current: currentVersion, latestTag: tag, url: url)
    }

    public nonisolated static func fetchFromNetwork(url: URL, userAgent: String) async throws -> Data {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.httpShouldHandleCookies = false
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        let (data, response) = try await URLSession(configuration: config).data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200, data.count < 1_000_000 else {
            throw URLError(.badServerResponse)
        }
        return data
    }
}
