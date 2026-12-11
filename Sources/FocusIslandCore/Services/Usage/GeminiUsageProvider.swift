import Foundation
import WebKit

/// Gemini usage. Loads gemini.google.com/usage in a hidden `WKWebView` that shares the default
/// WebKit data store (so the sign-in made in `GeminiSignInSheet` is reused), listens to the page's
/// own fetch/XHR responses through `networkInterceptorJS`, and falls back to reading percentages
/// from the page text. This depends on Google's page structure and may break when it changes.
/// The web view is released when the usage module is turned off (`tearDown`).
@MainActor
public final class GeminiUsageProvider: NSObject, WKNavigationDelegate {
    public static let usageURL = URL(string: "https://gemini.google.com/usage")!
    public static let safariUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"

    /// WebKit script message handler shared by the hidden fetcher, the sign-in window and the
    /// injected JavaScript below.
    public static let messageHandlerName = "geminiUsageCaptured"

    public static let networkInterceptorJS: String = """
    (function() {
      if (window.__focusIslandInstalled) return;
      window.__focusIslandInstalled = true;

      function notifyIfUsage(text) {
        try {
          if (typeof text === 'string' && (text.includes('getUsageInfo') || text.includes('GXU_FIVE_HOURLY') || text.includes('GXU_WEEKLY'))) {
            window.webkit.messageHandlers.\(GeminiUsageProvider.messageHandlerName).postMessage(text);
          }
        } catch (e) {}
      }

      const origFetch = window.fetch;
      window.fetch = async function(...args) {
        const res = await origFetch.apply(this, args);
        try {
          const url = (typeof args[0] === 'string') ? args[0] : (args[0] && args[0].url) || '';
          if (url.includes('executeQuery') || url.includes('BardChatUi') || url.includes('Usage')) {
            res.clone().text().then(notifyIfUsage).catch(() => {});
          }
        } catch (e) {}
        return res;
      };

      const origOpen = XMLHttpRequest.prototype.open;
      const origSend = XMLHttpRequest.prototype.send;
      XMLHttpRequest.prototype.open = function(method, url) {
        this.__lnUrl = url || '';
        return origOpen.apply(this, arguments);
      };
      XMLHttpRequest.prototype.send = function() {
        this.addEventListener('load', function() {
          try {
            if (typeof this.responseText === 'string') {
              notifyIfUsage(this.responseText);
            }
          } catch (e) {}
        });
        return origSend.apply(this, arguments);
      };
    })();
    """

    /// Hides WebAuthn from the page at document start. A passkey prompt cannot complete in this
    /// app's `WKWebView` (it ends in a Bluetooth error), so Google Sign-In (`accounts.google.com`)
    /// and Meta Sign-In (`auth.meta.com`) are made to fall straight back to password + phone
    /// prompt / 2FA code.
    public static let disableWebAuthnJS: String = """
    (function() {
      try {
        Object.defineProperty(window, 'PublicKeyCredential', {
          value: undefined,
          configurable: true,
          writable: false
        });
      } catch (e) {
        try { delete window.PublicKeyCredential; } catch (_) {}
      }
      try {
        if (navigator.credentials) {
          Object.defineProperty(navigator, 'credentials', {
            value: undefined,
            configurable: true,
            writable: false
          });
        }
      } catch (e) {}
    })();
    """

    private var webView: WKWebView?
    /// Keeps the page visible to WebKit while it is read (see `HiddenWebViewHost`).
    private let host = HiddenWebViewHost()
    private var loadContinuation: CheckedContinuation<Void, Error>?
    private var loadTimeoutTask: Task<Void, Never>?
    private var capturedSnapshot: AIUsageSnapshot?
    /// Bumped per fetch, so a fetch that was overtaken by a newer one does not tear down the web
    /// view the newer one is using.
    private var fetchGeneration: Int = 0

    public override init() {
        super.init()
    }

    public func fetchUsage() async -> AIUsageSnapshot {
        fetchGeneration += 1
        let myGeneration = fetchGeneration
        // Release the hidden web view (and its WebKit processes) as soon as this fetch is done.
        // The sign-in cookies stay in `WKWebsiteDataStore.default()`.
        defer {
            if myGeneration == fetchGeneration { tearDown() }
        }
        capturedSnapshot = nil
        do {
            try await loadUsagePage()
            guard let wv = webView else {
                return AIUsageSnapshot(platform: .gemini, state: .needsAuth(.geminiSignIn), sourceName: "Gemini Web")
            }

            let currentURL = wv.url?.absoluteString ?? ""
            if currentURL.contains("accounts.google.com") {
                return AIUsageSnapshot(platform: .gemini, state: .needsAuth(.geminiSignIn), sourceName: "Gemini Web")
            }

            // Wait up to 8 seconds for the page's own GraphQL request to be captured
            for _ in 0..<40 {
                if let snap = capturedSnapshot {
                    return snap
                }
                if (wv.url?.absoluteString ?? "").contains("accounts.google.com") {
                    return AIUsageSnapshot(platform: .gemini, state: .needsAuth(.geminiSignIn), sourceName: "Gemini Web")
                }
                try? await Task.sleep(nanoseconds: 200_000_000)
            }

            if let snap = capturedSnapshot {
                return snap
            }

            // DOM fallback if rendered text contains usage percentages
            let domJS = "return document.body ? document.body.innerText : '';"
            if let text = try await wv.callAsyncJavaScript(domJS, arguments: [:], in: nil, contentWorld: .page) as? String {
                if Self.isSignInPageText(text) {
                    return AIUsageSnapshot(platform: .gemini, state: .needsAuth(.geminiSignIn), sourceName: "Gemini Web")
                }
                if let fallback = Self.parseDOMUsageText(text) {
                    return fallback
                }
            }

            return AIUsageSnapshot(platform: .gemini, state: .needsAuth(.geminiConnect), sourceName: "Gemini Web")
        } catch {
            return Self.failureSnapshot(for: error)
        }
    }

    /// The page could not be loaded (offline, the 20 s timeout, a DNS or TLS failure): that is an
    /// error a plain retry may fix, not a missing sign-in, so the button retries instead of opening
    /// the sign-in window.
    public nonisolated static func failureSnapshot(for error: Error) -> AIUsageSnapshot {
        AIUsageSnapshot(platform: .gemini, state: .error(.from(error)), sourceName: "Gemini Web")
    }

    private func loadUsagePage() async throws {
        if webView == nil {
            let config = WKWebViewConfiguration()
            config.websiteDataStore = .default()
            let ucc = WKUserContentController()
            let script = WKUserScript(source: Self.networkInterceptorJS, injectionTime: .atDocumentStart, forMainFrameOnly: false)
            ucc.addUserScript(script)
            ucc.add(WeakScriptMessageHandler(target: self), name: Self.messageHandlerName)
            config.userContentController = ucc

            let wv = WKWebView(frame: CGRect(x: 0, y: 0, width: 960, height: 700), configuration: config)
            wv.customUserAgent = Self.safariUserAgent
            wv.navigationDelegate = self
            self.webView = wv
        }
        guard let wv = webView else { return }
        host.show(wv)
        loadTimeoutTask?.cancel()
        if let stale = loadContinuation {
            loadContinuation = nil
            stale.resume(throwing: CancellationError())
        }
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            self.loadContinuation = cont
            self.loadTimeoutTask = Task { @MainActor [weak self] in
                // A cancelled timeout must stop here; otherwise it would fail the *next* load.
                do { try await Task.sleep(nanoseconds: 20_000_000_000) } catch { return }
                guard let self, !Task.isCancelled, let pending = self.loadContinuation else { return }
                self.loadContinuation = nil
                self.webView?.stopLoading()
                pending.resume(throwing: URLError(.timedOut))
            }
            wv.load(URLRequest(url: Self.usageURL))
        }
    }

    /// The usage module was turned off: stop any page load and drop the hidden web view so
    /// nothing keeps running for it. A fetch still waiting on the page ends with an error.
    /// Signs out of Gemini by clearing Google / Gemini WebKit cookies and dropping the hidden web view.
    public func disconnect() async {
        tearDown()
        let store = WKWebsiteDataStore.default()
        let types = WKWebsiteDataStore.allWebsiteDataTypes()
        let records = await store.dataRecords(ofTypes: types)
        let matching = records.filter { record in
            let name = record.displayName.lowercased()
            return name.contains("google.com") || name.contains("gemini.google") || name.contains("gstatic.com") || name.contains("googleapis.com")
        }
        if !matching.isEmpty {
            await store.removeData(ofTypes: types, for: matching)
        }
    }

    public func tearDown() {
        loadTimeoutTask?.cancel()
        loadTimeoutTask = nil
        webView?.stopLoading()
        webView?.navigationDelegate = nil
        webView?.configuration.userContentController.removeScriptMessageHandler(forName: Self.messageHandlerName)
        webView = nil
        host.tearDown()
        capturedSnapshot = nil
        loadContinuation?.resume(throwing: CancellationError())
        loadContinuation = nil
    }

    public func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        loadTimeoutTask?.cancel()
        loadTimeoutTask = nil
        loadContinuation?.resume()
        loadContinuation = nil
    }

    public func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        loadTimeoutTask?.cancel()
        loadTimeoutTask = nil
        loadContinuation?.resume(throwing: error)
        loadContinuation = nil
    }

    public func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        loadTimeoutTask?.cancel()
        loadTimeoutTask = nil
        loadContinuation?.resume(throwing: error)
        loadContinuation = nil
    }

    /// Detects English and Chinese Google sign-in prompts when usage percentages are absent.
    public nonisolated static func isSignInPageText(_ text: String) -> Bool {
        guard !text.contains("%") else { return false }
        return text.localizedCaseInsensitiveContains("Sign in")
            || text.contains("登录")
            || text.contains("登入")
    }

    // MARK: - Pure Parsers (Unit-Tested)

    public static func parseGraphQLResponse(_ rawData: Data, now: Date = Date()) throws -> AIUsageSnapshot {
        var text = String(data: rawData, encoding: .utf8) ?? ""
        if text.hasPrefix(")]}'") {
            if let nl = text.firstIndex(of: "\n") {
                text = String(text[text.index(after: nl)...])
            }
        }
        guard let cleanData = text.data(using: .utf8) else {
            throw NSError(domain: "GeminiUsage", code: 1, userInfo: [NSLocalizedDescriptionKey: "JSON 解析失败"])
        }
        let root = try JSONSerialization.jsonObject(with: cleanData)

        var pools: [[String: Any]] = []
        if let dict = root as? [String: Any],
           let dataObj = dict["data"] as? [String: Any],
           let viewer = dataObj["viewer"] as? [String: Any],
           let rpcs = viewer["rpcs"] as? [String: Any],
           let usageInfo = rpcs["getUsageInfo"] as? [String: Any],
           let directPools = usageInfo["pools"] as? [[String: Any]] {
            pools = directPools
        } else {
            collectPoolDicts(from: root, into: &pools)
        }

        var fiveHour: UsageWindow?
        var weekly: UsageWindow?

        for pool in pools {
            let kind = (pool["poolType"] as? String) ?? (pool["id"] as? String) ?? (pool["type"] as? String) ?? ""
            guard let rawPct = pool["percentageUsed"] as? Double ?? (pool["percentageUsed"] as? Int).map(Double.init) else {
                continue
            }
            let normalized = rawPct <= 1.0 && rawPct > 0 ? rawPct * 100.0 : rawPct
            let resetDate = (pool["windowRefreshesAt"] as? String).flatMap(DateParsing.parseISO8601)

            if kind.contains("FIVE_HOURLY") {
                fiveHour = UsageWindow(label: "5h", usedPercent: normalized, resetsAt: resetDate)
            } else if kind.contains("WEEKLY") {
                weekly = UsageWindow(label: "7d", usedPercent: normalized, resetsAt: resetDate)
            } else if fiveHour == nil {
                fiveHour = UsageWindow(label: "5h", usedPercent: normalized, resetsAt: resetDate)
            }
        }

        guard fiveHour != nil || weekly != nil else {
            throw NSError(domain: "GeminiUsage", code: 2, userInfo: [NSLocalizedDescriptionKey: "未找到 GXU 配额池"])
        }

        return AIUsageSnapshot(
            platform: .gemini,
            primaryWindow: fiveHour ?? weekly,
            secondaryWindow: (fiveHour != nil) ? weekly : nil,
            state: .connected,
            updatedAt: now,
            sourceName: "Gemini Web"
        )
    }

    private static func collectPoolDicts(from node: Any, into result: inout [[String: Any]]) {
        if let dict = node as? [String: Any] {
            if dict["percentageUsed"] != nil {
                result.append(dict)
            }
            for (_, v) in dict {
                collectPoolDicts(from: v, into: &result)
            }
        } else if let arr = node as? [Any] {
            for item in arr {
                collectPoolDicts(from: item, into: &result)
            }
        }
    }

    public static func parseDOMUsageText(_ text: String, now: Date = Date()) -> AIUsageSnapshot? {
        guard let regex = try? NSRegularExpression(pattern: #"(\d{1,3}(?:\.\d+)?)\s*%"#) else {
            return nil
        }
        let nsText = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: nsText.length))
        let values: [Double] = matches.compactMap { m in
            guard m.numberOfRanges > 1 else { return nil }
            return Double(nsText.substring(with: m.range(at: 1)))
        }
        guard let first = values.first else { return nil }
        let secondVal: Double? = values.count > 1 ? values[1] : nil
        return AIUsageSnapshot(
            platform: .gemini,
            primaryWindow: UsageWindow(label: "5h", usedPercent: first),
            secondaryWindow: secondVal.map { UsageWindow(label: "7d", usedPercent: $0) },
            state: .connected,
            updatedAt: now,
            sourceName: "Gemini Page"
        )
    }
}

extension GeminiUsageProvider: WKScriptMessageHandler {
    public func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == Self.messageHandlerName,
              let body = message.body as? String,
              let data = body.data(using: .utf8),
              let snap = try? Self.parseGraphQLResponse(data) else {
            return
        }
        capturedSnapshot = snap
    }
}

public final class WeakScriptMessageHandler: NSObject, WKScriptMessageHandler {
    private weak var target: WKScriptMessageHandler?

    public init(target: WKScriptMessageHandler) {
        self.target = target
    }

    public func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(userContentController, didReceive: message)
    }
}
