import Foundation
import WebKit

/// Claude usage read from claude.ai, with the sign-in made in FocusIsland's claude.ai window
/// (cookies in `WKWebsiteDataStore.default()`).
///
/// Anthropic's OAuth usage endpoint (`ClaudeUsageProvider`) shares one small limit with Claude Code
/// and the Claude desktop app, and often answers 429 with a Retry-After of most of an hour. This is
/// the backup the user can turn on for that time: claude.ai's own usage endpoint has a limit of its
/// own. A windowless web view opens a tiny claude.ai file (so the page runs on claude.ai), then
/// asks claude.ai for the organization list and that organization's usage from inside the page:
/// the cookies never leave WebKit and nothing but the 5 h / 7 d percentages and reset times is kept.
/// These are claude.ai's internal endpoints, not a public API, and may change.
@MainActor
public final class ClaudeWebUsageProvider: NSObject, WKNavigationDelegate {
    public static let loginURL = URL(string: "https://claude.ai/login")!
    /// A tiny same-origin file to stand on before calling claude.ai's API (the app itself is several MB).
    public static let anchorURL = URL(string: "https://claude.ai/robots.txt")!
    public static let organizationsPath = "/api/organizations"
    public nonisolated static let sourceName = "claude.ai"

    /// Run inside the claude.ai page: one same-origin request, answered as `{status, body}`.
    public static let fetchJS = """
    const r = await fetch(path, { credentials: 'include', headers: { 'Accept': 'application/json' } });
    return { status: r.status, body: await r.text() };
    """

    private var webView: WKWebView?
    private var loadContinuation: CheckedContinuation<Void, Error>?
    private var loadTimeoutTask: Task<Void, Never>?
    /// The organization that answered last time, asked first next time.
    private var organizationID: String?
    private var fetchGeneration = 0

    public override init() {
        super.init()
    }

    public func fetchUsage() async -> AIUsageSnapshot {
        fetchGeneration += 1
        let mine = fetchGeneration
        defer { if mine == fetchGeneration { tearDown() } }
        do {
            try await loadAnchor()
            guard let wv = webView else { return Self.snapshot(.error(.requestFailed)) }
            if Self.isSignInURL(wv.url) { return Self.signedOut }

            let orgs = try await Self.request(Self.organizationsPath, in: wv)
            if let state = Self.failureState(status: orgs.status, body: orgs.body) { return Self.snapshot(state) }
            var ids = Self.chatOrganizationIDs(fromJSON: Data(orgs.body.utf8))
            guard !ids.isEmpty else { return Self.snapshot(.error(.usageUnreadable)) }
            if let known = organizationID, let index = ids.firstIndex(of: known) {
                ids.remove(at: index)
                ids.insert(known, at: 0)
            }
            for id in ids.prefix(3) {
                let usage = try await Self.request("\(Self.organizationsPath)/\(id)/usage", in: wv)
                if usage.status == 429 { return Self.snapshot(.error(.rateLimited(retryAfterSeconds: nil))) }
                if (200..<300).contains(usage.status), let snap = Self.parseUsage(Data(usage.body.utf8)) {
                    organizationID = id
                    return snap
                }
            }
            return Self.snapshot(.error(.usageUnreadable))
        } catch {
            return Self.snapshot(.error(.from(error)))
        }
    }

    // MARK: - Pure parsing (unit-tested)

    nonisolated static let signedOut = snapshot(.needsAuth(.claudeWebSignIn))

    nonisolated static func snapshot(_ state: ProviderConnectionState) -> AIUsageSnapshot {
        AIUsageSnapshot(platform: .claude, state: state, sourceName: sourceName)
    }

    /// What a non-2xx answer from claude.ai means, or nil when it is a success.
    /// 401, and a 403 whose body is claude.ai's own JSON error, are a missing sign-in; a 403 page
    /// (Cloudflare's check) is a passing failure, since the sign-in itself may still be fine.
    public nonisolated static func failureState(status: Int, body: String) -> ProviderConnectionState? {
        if (200..<300).contains(status) { return nil }
        if status == 401 { return .needsAuth(.claudeWebSignIn) }
        if status == 403 {
            let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.hasPrefix("{") ? .needsAuth(.claudeWebSignIn) : .error(.usageUnreadable)
        }
        if status == 429 { return .error(.rateLimited(retryAfterSeconds: nil)) }
        return .error(.http(status: status))
    }

    /// The organizations that have Claude chat plans, best first (Max, then Pro, then any chat
    /// organization); an API-only organization is left out. Empty when `data` is not the list.
    public nonisolated static func chatOrganizationIDs(fromJSON data: Data) -> [String] {
        guard let list = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] else { return [] }
        let ranked: [(rank: Int, index: Int, id: String)] = list.enumerated().compactMap { index, org in
            guard let id = org["uuid"] as? String, !id.isEmpty else { return nil }
            let capabilities = (org["capabilities"] as? [String] ?? []).map { $0.lowercased() }
            let rank: Int
            if capabilities.contains(where: { $0.contains("max") }) {
                rank = 0
            } else if capabilities.contains(where: { $0.contains("pro") }) {
                rank = 1
            } else if capabilities.contains("chat") || capabilities.isEmpty {
                rank = 2
            } else {
                return nil
            }
            return (rank, index, id)
        }
        return ranked.sorted { ($0.rank, $0.index) < ($1.rank, $1.index) }.map(\.id)
    }

    /// claude.ai's usage answer (`five_hour` / `seven_day`, the same shape as the OAuth endpoint's),
    /// or nil when neither window is in it.
    public nonisolated static func parseUsage(_ data: Data, now: Date = Date()) -> AIUsageSnapshot? {
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              json.keys.contains("five_hour") || json.keys.contains("seven_day"),
              var snap = try? ClaudeUsageProvider.parseUsageResponse(data, now: now) else { return nil }
        snap.sourceName = sourceName
        return snap
    }

    public nonisolated static func isSignInURL(_ url: URL?) -> Bool {
        guard let url, let host = url.host?.lowercased() else { return false }
        guard host == "claude.ai" || host.hasSuffix(".claude.ai") else { return false }
        let path = url.path.lowercased()
        return path.hasPrefix("/login") || path.hasPrefix("/magic-link") || path.hasPrefix("/logout")
    }

    // MARK: - Web view

    private static func request(_ path: String, in webView: WKWebView) async throws -> (status: Int, body: String) {
        let result = try await webView.callAsyncJavaScript(fetchJS, arguments: ["path": path], in: nil, contentWorld: .page)
        let dict = result as? [String: Any] ?? [:]
        let status = (dict["status"] as? NSNumber)?.intValue ?? 0
        return (status, dict["body"] as? String ?? "")
    }

    private func loadAnchor() async throws {
        if webView == nil {
            let config = WKWebViewConfiguration()
            config.websiteDataStore = .default()
            let wv = WKWebView(frame: CGRect(x: 0, y: 0, width: 400, height: 300), configuration: config)
            wv.customUserAgent = GeminiUsageProvider.safariUserAgent
            wv.navigationDelegate = self
            webView = wv
        }
        guard let wv = webView else { return }
        loadTimeoutTask?.cancel()
        if let stale = loadContinuation {
            loadContinuation = nil
            stale.resume(throwing: CancellationError())
        }
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            loadContinuation = cont
            loadTimeoutTask = Task { @MainActor [weak self] in
                do { try await Task.sleep(nanoseconds: 15_000_000_000) } catch { return }
                guard let self, !Task.isCancelled, let pending = self.loadContinuation else { return }
                self.loadContinuation = nil
                self.webView?.stopLoading()
                pending.resume(throwing: URLError(.timedOut))
            }
            wv.load(URLRequest(url: Self.anchorURL))
        }
    }

    /// Drops the web view and ends a fetch still waiting on it.
    public func tearDown() {
        loadTimeoutTask?.cancel()
        loadTimeoutTask = nil
        webView?.stopLoading()
        webView?.navigationDelegate = nil
        webView = nil
        loadContinuation?.resume(throwing: CancellationError())
        loadContinuation = nil
    }

    /// Signs FocusIsland out of claude.ai: removes claude.ai's WebKit records (cookies, storage).
    public func clearCookies() async {
        organizationID = nil
        let store = WKWebsiteDataStore.default()
        let types = WKWebsiteDataStore.allWebsiteDataTypes()
        let records = await store.dataRecords(ofTypes: types)
        let matching = records.filter { record in
            let name = record.displayName.lowercased()
            return name == "claude.ai" || name.hasSuffix(".claude.ai") || name.contains("anthropic.com")
        }
        if !matching.isEmpty {
            await store.removeData(ofTypes: types, for: matching)
        }
    }

    private func finishLoad(_ error: Error?) {
        loadTimeoutTask?.cancel()
        loadTimeoutTask = nil
        guard let cont = loadContinuation else { return }
        loadContinuation = nil
        if let error { cont.resume(throwing: error) } else { cont.resume() }
    }

    public func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        finishLoad(nil)
    }

    public func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        finishLoad(error)
    }

    public func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        finishLoad(error)
    }
}
