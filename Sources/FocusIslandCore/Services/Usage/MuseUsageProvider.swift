import Foundation
import WebKit

/// Muse usage. Loads muse.ai (Settings › General) in a hidden `WKWebView` that shares the default
/// WebKit data store (so the sign-in made in `MuseSignInSheet` is reused), listens to the page's
/// own fetch/XHR responses through `networkInterceptorJS`, and reads the "Usage … % used" block
/// from the page text. This depends on the page structure and may break when it changes.
/// The web view is released when the usage module is turned off (`tearDown`).
@MainActor
public final class MuseUsageProvider: NSObject, WKNavigationDelegate {
    public static let usageURL = URL(string: "https://muse.ai/?settings_tab=general")!

    /// WebKit script message handler shared by the hidden fetcher, the sign-in window and the
    /// injected JavaScript below.
    public static let messageHandlerName = "museUsageCaptured"

    /// WebKit script message handler for the page text posted by `domObserverJS`.
    public static let domMessageHandlerName = "museDomCaptured"

    /// JavaScript helpers shared by the scripts below: text and element lookup that also reach
    /// into open shadow roots.
    private static let domHelpersJS: String = #"""
    function fiShadowRoots(root, out, depth) {
      if (!root || depth > 8 || out.length > 300) return out;
      var all;
      try { all = root.querySelectorAll('*'); } catch (e) { return out; }
      for (var i = 0; i < all.length; i++) {
        var sr = all[i].shadowRoot;
        if (sr) {
          out.push(sr);
          fiShadowRoots(sr, out, depth + 1);
        }
      }
      return out;
    }
    function fiOwnText(node) {
      try {
        if (node.nodeType === 1) return node.innerText || '';
        var out = [];
        var kids = node.children || [];
        for (var i = 0; i < kids.length; i++) {
          var tag = kids[i].tagName;
          if (tag === 'STYLE' || tag === 'SCRIPT' || tag === 'LINK') continue;
          var t = kids[i].innerText || '';
          if (t) out.push(t);
        }
        return out.join('\n');
      } catch (e) { return ''; }
    }
    // Dialog text first (the Settings sheet), then the root and every open shadow root under it.
    function collectText(root) {
      if (!root) return '';
      var roots = [root].concat(fiShadowRoots(root, [], 0));
      var parts = [];
      for (var i = 0; i < roots.length; i++) {
        try {
          var dialogs = roots[i].querySelectorAll('[role="dialog"], [aria-modal="true"]');
          for (var j = 0; j < dialogs.length; j++) {
            var d = dialogs[j].innerText || '';
            if (d) parts.push(d);
          }
        } catch (e) {}
      }
      for (var k = 0; k < roots.length; k++) {
        var t = fiOwnText(roots[k]);
        if (t) parts.push(t);
      }
      return parts.join('\n');
    }
    function deepQueryAll(selector) {
      var roots = [document].concat(fiShadowRoots(document, [], 0));
      var found = [];
      for (var i = 0; i < roots.length; i++) {
        try {
          var list = roots[i].querySelectorAll(selector);
          for (var j = 0; j < list.length; j++) found.push(list[j]);
        } catch (e) {}
      }
      return found;
    }
    function hasUsageText(text) {
      if (!text || text.indexOf('%') === -1) return false;
      return /%[\s​]*used|usage|weekly\s+limit|resets?\s+(?:on|in)|已用|已使用|用量|配额|配額/i.test(text);
    }
    """#

    /// Runs in every muse.ai / meta.ai frame (main page and embedded Settings subframes): posts
    /// the page text, shadow roots included, whenever it shows a usage percentage.
    public static let domObserverJS: String = #"""
    (function() {
      if (window.__fiMuseDomInstalled) return;
      window.__fiMuseDomInstalled = true;

      var host = (window.location && window.location.hostname) || '';
      function onHost(h) { return host === h || host.endsWith('.' + h); }
      if (!onHost('muse.ai') && !onHost('meta.ai')) return;

      \#(MuseUsageProvider.domHelpersJS)

      var lastPosted = '';
      var pending = null;

      function scan() {
        try {
          if (!document.body) return;
          var text = collectText(document.body);
          if (!hasUsageText(text)) return;
          if (text.length > 50000) {
            // Keep the part around the usage block rather than the head of a long chat page.
            var at = text.search(/%[\s​]*used|weekly\s+limit|已用|已使用/i);
            var start = at > 2000 ? at - 2000 : 0;
            text = text.substring(start, start + 50000);
          }
          if (text === lastPosted) return;
          lastPosted = text;
          window.webkit.messageHandlers.\#(MuseUsageProvider.domMessageHandlerName).postMessage(text);
        } catch (e) {}
      }

      function schedule() {
        if (pending) return;
        pending = setTimeout(function() { pending = null; scan(); }, 250);
      }

      setInterval(scan, 800);
      try {
        new MutationObserver(schedule).observe(document.documentElement, { childList: true, subtree: true, characterData: true });
      } catch (e) {}
      scan();
    })();
    """#

    /// Function body for `callAsyncJavaScript`: the page text, shadow roots included.
    public static let readDOMTextJS: String = #"""
    \#(MuseUsageProvider.domHelpersJS)
    return document.body ? collectText(document.body) : '';
    """#

    /// Posts the text of muse.ai / meta.ai fetch and XHR responses that mention a usage field.
    public static let networkInterceptorJS: String = """
    (function() {
      if (window.__fiMuseInstalled) return;
      window.__fiMuseInstalled = true;

      var host = (window.location && window.location.hostname) || '';
      function onHost(h) { return host === h || host.endsWith('.' + h); }
      if (!onHost('muse.ai') && !onHost('meta.ai')) return;

      var keywords = ['usage_percentage', 'weekly_usage', 'weeklyUsage', 'quota', 'free_plan', 'weekly_limit', 'used_percent', 'usage_percent', 'percent_used', 'usagePercent', 'usedPercent', 'resets_at', 'reset_at'];

      function notifyIfUsage(text) {
        try {
          if (typeof text !== 'string' || text.length > 2000000) return;
          for (var i = 0; i < keywords.length; i++) {
            if (text.indexOf(keywords[i]) !== -1) {
              window.webkit.messageHandlers.\(MuseUsageProvider.messageHandlerName).postMessage(text);
              return;
            }
          }
        } catch (e) {}
      }

      const origFetch = window.fetch;
      if (typeof origFetch === 'function') {
        window.fetch = async function(...args) {
          const res = await origFetch.apply(this, args);
          try {
            res.clone().text().then(notifyIfUsage).catch(() => {});
          } catch (e) {}
          return res;
        };
      }

      const origSend = XMLHttpRequest.prototype.send;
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

    /// Function body for `callAsyncJavaScript`: returns the page text, opening Settings once when
    /// the usage block is not on screen yet.
    public static let openSettingsAndReadDOMJS: String = #"""
    \#(MuseUsageProvider.domHelpersJS)
    var text = document.body ? collectText(document.body) : '';
    // Stricter than the observer's check: a chat that merely mentions "usage" and a percentage
    // must not stop Settings from being opened.
    if (text.indexOf('%') !== -1 && /%[\s​]*used|weekly\s+limit|resets?\s+(?:on|in)|已用|已使用/i.test(text)) {
      return text;
    }

    function isVisible(el) {
      try {
        var r = el.getBoundingClientRect();
        if (r.width <= 0 || r.height <= 0) return false;
        var s = window.getComputedStyle(el);
        return s.visibility !== 'hidden' && s.display !== 'none';
      } catch (e) { return false; }
    }
    function labelOf(el) {
      return ((el.innerText || el.textContent || '') + '').replace(/\s+/g, ' ').trim();
    }
    function clickEl(el) {
      try {
        if (typeof el.click === 'function') { el.click(); return; }
        el.dispatchEvent(new MouseEvent('click', { bubbles: true, cancelable: true, view: window }));
      } catch (e) {}
    }

    var clickables = deepQueryAll('button, [role="button"], [role="tab"], [role="menuitem"], a');
    var handled = false;

    // Settings is already open on another tab: switch to General, where the Usage block is.
    if (deepQueryAll('[role="dialog"], [aria-modal="true"]').some(isVisible)) {
      for (var g = 0; g < clickables.length; g++) {
        if (isVisible(clickables[g]) && labelOf(clickables[g]) === 'General') {
          handled = true;
          if (!window.__fiClickedGeneral && text.indexOf('Usage') === -1) {
            window.__fiClickedGeneral = true;
            clickEl(clickables[g]);
          }
          break;
        }
      }
    }

    if (!handled && !window.__fiClickedSettings) {
      var button = null;
      var explicit = deepQueryAll('button[aria-label*="Settings" i], [title*="Settings" i], [data-testid*="settings" i], [aria-label*="设置"], [aria-label*="設定"]');
      for (var i = 0; i < explicit.length && !button; i++) {
        if (isVisible(explicit[i])) button = explicit[i];
      }
      for (var j = 0; j < clickables.length && !button; j++) {
        if (isVisible(clickables[j]) && labelOf(clickables[j]) === 'Settings') button = clickables[j];
      }
      if (!button) {
        // Fallback: the bottom-most small control of the bottom-left sidebar rail.
        var rail = [];
        var candidates = deepQueryAll('button, [role="button"], [tabindex="0"], svg');
        for (var k = 0; k < candidates.length; k++) {
          var el = candidates[k];
          if (el.tagName && el.tagName.toLowerCase() === 'svg') {
            el = (el.closest && el.closest('button, [role="button"], [tabindex], a')) || el.parentElement;
          }
          if (!el || rail.indexOf(el) !== -1 || !isVisible(el)) continue;
          var rect = el.getBoundingClientRect();
          if (rect.left < 72 && rect.bottom > window.innerHeight - 90 && rect.width <= 64 && rect.height <= 64) {
            rail.push(el);
          }
        }
        rail.sort(function(a, b) {
          var ra = a.getBoundingClientRect();
          var rb = b.getBoundingClientRect();
          return (rb.bottom - ra.bottom) || (ra.left - rb.left);
        });
        if (rail.length > 0) button = rail[0];
      }
      if (button) {
        window.__fiClickedSettings = true;
        clickEl(button);
      }
    }
    return document.body ? collectText(document.body) : '';
    """#

    private static let sourceName = "Muse Web"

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
        let started = Date()
        let snapshot = await readUsage()
        host.hide()
        let elapsed = Int(Date().timeIntervalSince(started) * 1000)
        UsageDiagnostics.record(.muse, "\(Self.outcome(of: snapshot)) \(elapsed)ms \(lastPageState)")
        return snapshot
    }

    /// One word for the log: connected 12%, signIn, unreadable, error(…).
    nonisolated static func outcome(of snapshot: AIUsageSnapshot) -> String {
        switch snapshot.state {
        case .connected: return "connected \(Int(snapshot.primaryWindow?.usedPercent ?? -1))%"
        case .needsAuth(.museSignIn): return "signIn"
        case .needsAuth(.museConnect): return "unreadable"
        case .needsAuth(let reason): return "needsAuth(\(reason))"
        case .error(let reason): return "error(\(reason))"
        case .loading: return "loading"
        }
    }

    /// Page path, visibility and load state at the end of the last read, for the log.
    private var lastPageState = ""

    private func readUsage() async -> AIUsageSnapshot {
        fetchGeneration += 1
        let myGeneration = fetchGeneration
        lastPageState = ""
        // Release the hidden web view (and its WebKit processes) as soon as this fetch is done.
        // The sign-in cookies stay in `WKWebsiteDataStore.default()`.
        defer {
            if myGeneration == fetchGeneration { tearDown() }
        }
        capturedSnapshot = nil
        let signIn = AIUsageSnapshot(platform: .muse, state: .needsAuth(.museSignIn), sourceName: Self.sourceName)
        do {
            try await loadUsagePage()
            guard let wv = webView else { return signIn }
            if Self.isSignInURL(wv.url) { return signIn }

            // Up to ~16 seconds for the page's own request to be captured or the Usage block to
            // render (a busy Mac can take more than 8 s, which used to read as "Connect Muse").
            for _ in 0..<40 {
                if let snap = capturedSnapshot { return snap }
                if Self.isSignInURL(wv.url) { return signIn }
                let result = try? await wv.callAsyncJavaScript(Self.openSettingsAndReadDOMJS, arguments: [:], in: nil, contentWorld: .page)
                if let text = result as? String {
                    if Self.isSignInPageText(text) { return signIn }
                    if let parsed = Self.parseDOMUsageText(text) { return parsed }
                }
                try? await Task.sleep(nanoseconds: 400_000_000)
                // Torn down (module or platform switched off) while waiting.
                if webView == nil { break }
            }

            if let snap = capturedSnapshot { return snap }
            if let state = try? await wv.callAsyncJavaScript(
                "return [location.pathname, document.visibilityState, document.readyState, (document.body ? document.body.innerText.length : 0)].join(' ');",
                arguments: [:], in: nil, contentWorld: .page) as? String {
                lastPageState = state
            }
            // Not a sign-in page, but no usage either. `UsageCoordinator` keeps the last numbers
            // (or offers Retry) and only asks to connect after a few of these in a row.
            return AIUsageSnapshot(platform: .muse, state: .needsAuth(.museConnect), sourceName: Self.sourceName)
        } catch {
            return Self.failureSnapshot(for: error)
        }
    }

    /// The page could not be loaded (offline, the 20 s timeout, a DNS or TLS failure): an error a
    /// plain retry may fix, not a missing sign-in.
    public nonisolated static func failureSnapshot(for error: Error) -> AIUsageSnapshot {
        AIUsageSnapshot(platform: .muse, state: .error(.from(error)), sourceName: "Muse Web")
    }

    private func loadUsagePage() async throws {
        if webView == nil {
            let config = WKWebViewConfiguration()
            config.websiteDataStore = .default()
            let ucc = WKUserContentController()
            ucc.addUserScript(WKUserScript(source: GeminiUsageProvider.disableWebAuthnJS, injectionTime: .atDocumentStart, forMainFrameOnly: false))
            ucc.addUserScript(WKUserScript(source: Self.networkInterceptorJS, injectionTime: .atDocumentStart, forMainFrameOnly: false))
            ucc.addUserScript(WKUserScript(source: Self.domObserverJS, injectionTime: .atDocumentEnd, forMainFrameOnly: false))
            ucc.add(WeakScriptMessageHandler(target: self), name: Self.messageHandlerName)
            ucc.add(WeakScriptMessageHandler(target: self), name: Self.domMessageHandlerName)
            config.userContentController = ucc

            let wv = WKWebView(frame: CGRect(x: 0, y: 0, width: 1100, height: 760), configuration: config)
            wv.customUserAgent = GeminiUsageProvider.safariUserAgent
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

    /// Stops any page load and drops the hidden web view so nothing keeps running for it.
    /// A fetch still waiting on the page ends with an error.
    public func tearDown() {
        loadTimeoutTask?.cancel()
        loadTimeoutTask = nil
        webView?.stopLoading()
        webView?.navigationDelegate = nil
        webView?.configuration.userContentController.removeScriptMessageHandler(forName: Self.messageHandlerName)
        webView?.configuration.userContentController.removeScriptMessageHandler(forName: Self.domMessageHandlerName)
        webView = nil
        host.tearDown()
        capturedSnapshot = nil
        loadContinuation?.resume(throwing: CancellationError())
        loadContinuation = nil
    }

    /// Signs out of Muse by removing the muse.ai / meta.ai / meta.com records from the shared
    /// WebKit data store.
    public func clearCookies() async {
        let store = WKWebsiteDataStore.default()
        let types = WKWebsiteDataStore.allWebsiteDataTypes()
        let records = await store.dataRecords(ofTypes: types)
        let matching = records.filter { record in
            let name = record.displayName.lowercased()
            return name.contains("muse.ai") || name.contains("meta.ai") || name.contains("meta.com")
        }
        if !matching.isEmpty {
            await store.removeData(ofTypes: types, for: matching)
        }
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

    // MARK: - Pure Parsers (Unit-Tested)

    /// True when the web view ended up on a Meta / Muse sign-in page instead of the app.
    public nonisolated static func isSignInURL(_ url: URL?) -> Bool {
        guard let url else { return false }
        let host = (url.host ?? "").lowercased()
        for signInHost in ["auth.meta.com", "auth.muse.ai", "accountscenter.meta.com"] {
            if host == signInHost || host.hasSuffix("." + signInHost) { return true }
        }
        let path = url.path.lowercased()
        return path.hasPrefix("/access") || path.hasPrefix("/login")
    }

    /// Detects a compact English or Chinese sign-in screen. A signed-in workspace is never one,
    /// even when its chat history mentions signing in.
    public nonisolated static func isSignInPageText(_ text: String) -> Bool {
        guard !text.contains("%"), text.count <= 1200 else { return false }
        let workspaceMarkers = ["Chats", "Settings", "Message", "Log out", "Connected", "Redeem invite code", "Weekly limit"]
        if workspaceMarkers.contains(where: { text.contains($0) })
            || text.localizedCaseInsensitiveContains("scheduled tasks") {
            return false
        }
        let signInMarkers = ["Sign in", "Log in", "Continue with Meta", "Continue with Facebook", "Continue with Instagram"]
        return signInMarkers.contains(where: { text.localizedCaseInsensitiveContains($0) })
            || text.contains("登录")
            || text.contains("登入")
    }

    /// Reads the Settings › General usage block, e.g. `Usage / Free plan / 0% used / Weekly limit
    /// resets on Dec 15`, in whichever order the page lays those lines out.
    public nonisolated static func parseDOMUsageText(_ rawText: String, now: Date = Date()) -> AIUsageSnapshot? {
        // No-break, zero-width and narrow no-break spaces and the BOM read as plain spaces.
        let blanks: Set<UInt32> = [0x00A0, 0x200B, 0x202F, 0xFEFF]
        var scalars = String.UnicodeScalarView()
        for scalar in rawText.unicodeScalars {
            scalars.append(blanks.contains(scalar.value) ? " " : scalar)
        }
        let text = String(scalars)

        let digits = #"(\d{1,3}(?:\.\d+)?)"#
        let percentPatterns: [String] = [
            digits + #"\s*%\s*(?:used|已用|已使用)"#,
            #"(?:已用|已使用)\s*"# + digits + #"\s*%"#,
            #"(?:Usage|用量|配额|配額|Weekly\s+limit|Free\s+plan|Pro\s+plan|Plus\s+plan)[\s\S]{0,240}?"# + digits + #"\s*%"#,
            digits + #"\s*%[\s\S]{0,140}?(?:Weekly\s+limit|resets?\s+(?:on|in)|每周|每週|重置)"#
        ]
        var matched: Double?
        for pattern in percentPatterns {
            if let groups = firstMatch(pattern, in: text, caseInsensitive: true),
               let raw = groups.first ?? nil, let value = Double(raw) {
                matched = value
                break
            }
        }
        guard let percent = matched else { return nil }

        let label: String
        if text.localizedCaseInsensitiveContains("Weekly") || text.contains("每周") || text.contains("每週") {
            label = "7d"
        } else if text.localizedCaseInsensitiveContains("Daily") || text.contains("每日") {
            label = "1d"
        } else if text.localizedCaseInsensitiveContains("5h") || text.localizedCaseInsensitiveContains("5-hour") {
            label = "5h"
        } else {
            label = "7d"
        }

        var resetsAt: Date?
        if let groups = firstMatch(#"resets?\s+on\s+([A-Za-z]{3,9})\s+(\d{1,2})(?:,\s*(\d{4}))?"#, in: text, caseInsensitive: true),
           groups.count == 3, let month = groups[0], let day = groups[1].flatMap({ Int($0) }) {
            resetsAt = resolveResetDate(month: month, day: day, year: groups[2].flatMap { Int($0) }, now: now)
        }
        // "resets in 2d 3h" / "resets in 45m"; `m(?!o)` keeps "3 months" from reading as minutes.
        if resetsAt == nil,
           let groups = firstMatch(#"resets?\s+in\s+(?:(\d+)\s*d)?\s*(?:(\d+)\s*h)?\s*(?:(\d+)\s*m(?!o))?"#, in: text, caseInsensitive: true),
           groups.count == 3 {
            let days = groups[0].flatMap { Double($0) } ?? 0
            let hours = groups[1].flatMap { Double($0) } ?? 0
            let minutes = groups[2].flatMap { Double($0) } ?? 0
            let seconds = days * 86_400 + hours * 3_600 + minutes * 60
            if seconds > 0 {
                resetsAt = now.addingTimeInterval(seconds)
            }
        }

        return AIUsageSnapshot(
            platform: .muse,
            primaryWindow: UsageWindow(label: label, usedPercent: percent, resetsAt: resetsAt),
            state: .connected,
            updatedAt: now,
            sourceName: "Muse Web"
        )
    }

    /// Walks a JSON reply for a usage percentage (and the reset time next to it, if any).
    public nonisolated static func parseNetworkResponse(_ data: Data, now: Date = Date()) -> AIUsageSnapshot? {
        guard let root = jsonObject(from: data), let found = findUsage(in: root, depth: 0) else { return nil }
        return AIUsageSnapshot(
            platform: .muse,
            primaryWindow: UsageWindow(label: "7d", usedPercent: found.percent, resetsAt: found.resetsAt),
            state: .connected,
            updatedAt: now,
            sourceName: "Muse Web"
        )
    }

    // MARK: - Parser helpers

    private nonisolated static let percentKeys = [
        "used_percent", "usage_percent", "percent_used", "usedPercent", "usagePercent", "weekly_limit_used_percent",
        "usage_percentage", "weekly_usage_percent", "weeklyUsagePercent"
    ]
    private nonisolated static let resetKeys = ["reset_at", "resets_at", "resetAt"]
    private nonisolated static let monthNames = [
        "january", "february", "march", "april", "may", "june",
        "july", "august", "september", "october", "november", "december"
    ]

    /// Capture groups (1…n) of the first match; a group that did not take part is nil.
    private nonisolated static func firstMatch(_ pattern: String, in text: String, caseInsensitive: Bool) -> [String?]? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: caseInsensitive ? [.caseInsensitive] : []) else {
            return nil
        }
        let nsText = text as NSString
        guard let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: nsText.length)),
              match.numberOfRanges > 1 else {
            return nil
        }
        return (1..<match.numberOfRanges).map { index in
            let range = match.range(at: index)
            return range.location == NSNotFound ? nil : nsText.substring(with: range)
        }
    }

    /// `Dec 15` / `January 3, 2027` as the start of that day in the current calendar. Without a
    /// year it is this year's date, or next year's when that is more than a day in the past
    /// (a `Jan 3` read on Dec 28).
    private nonisolated static func resolveResetDate(month: String, day: Int, year: Int?, now: Date) -> Date? {
        let token = month.lowercased()
        guard token.count >= 3, (1...31).contains(day),
              let monthIndex = monthNames.firstIndex(where: { $0.hasPrefix(token) }) else {
            return nil
        }
        let calendar = Calendar.current
        func date(in year: Int) -> Date? {
            calendar.date(from: DateComponents(year: year, month: monthIndex + 1, day: day))
        }
        if let year { return date(in: year) }
        let thisYear = calendar.component(.year, from: now)
        guard let candidate = date(in: thisYear) else { return nil }
        if candidate < now.addingTimeInterval(-86_400) {
            return date(in: thisYear + 1)
        }
        return candidate
    }

    /// The JSON value in `data`, also when it follows an anti-hijacking prefix such as `for (;;);`.
    private nonisolated static func jsonObject(from data: Data) -> Any? {
        if let direct = try? JSONSerialization.jsonObject(with: data) { return direct }
        guard let text = String(data: data, encoding: .utf8),
              let start = text.firstIndex(where: { $0 == "{" || $0 == "[" }),
              start != text.startIndex else {
            return nil
        }
        return try? JSONSerialization.jsonObject(with: Data(text[start...].utf8))
    }

    private nonisolated static func number(_ value: Any?) -> Double? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        let double = number.doubleValue
        return double.isFinite ? double : nil
    }

    private nonisolated static func resetDate(in dict: [String: Any]) -> Date? {
        for key in resetKeys {
            if let epoch = number(dict[key]) {
                guard epoch > 0 else { continue }
                // Milliseconds when far beyond any plausible seconds value.
                return Date(timeIntervalSince1970: epoch > 1_000_000_000_000 ? epoch / 1000 : epoch)
            }
            if let text = dict[key] as? String, let date = DateParsing.parseISO8601(text) {
                return date
            }
        }
        return nil
    }

    private nonisolated static func findUsage(in node: Any, depth: Int) -> (percent: Double, resetsAt: Date?)? {
        guard depth < 32 else { return nil }
        if let dict = node as? [String: Any] {
            for key in percentKeys {
                // Above 100 is some unrelated counter, not a percentage.
                if let percent = number(dict[key]), percent >= 0, percent <= 100 {
                    return (percent, resetDate(in: dict))
                }
            }
            // Sorted so the same reply always gives the same answer.
            for key in dict.keys.sorted() {
                if let value = dict[key], let found = findUsage(in: value, depth: depth + 1) {
                    return found
                }
            }
        } else if let array = node as? [Any] {
            for item in array {
                if let found = findUsage(in: item, depth: depth + 1) {
                    return found
                }
            }
        }
        return nil
    }
}

extension MuseUsageProvider: WKScriptMessageHandler {
    public func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? String else { return }
        let snap: AIUsageSnapshot?
        switch message.name {
        case Self.messageHandlerName:
            snap = Self.parseNetworkResponse(Data(body.utf8))
        case Self.domMessageHandlerName:
            snap = Self.parseDOMUsageText(body)
        default:
            snap = nil
        }
        if let snap {
            capturedSnapshot = snap
        }
    }
}
