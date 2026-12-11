import AppKit
import SwiftUI
import WebKit
import FocusIslandCore

/// Under the Claude row in Settings: the claude.ai backup (`ClaudeWebUsageProvider`). Anthropic's
/// usage endpoint shares its small limit with Claude Code and the Claude desktop app; while it
/// answers "too many requests", usage is read from claude.ai with a sign-in made here once.
struct ClaudeWebBackupRow: View {
    @ObservedObject var usageCoordinator: UsageCoordinator
    let language: ResolvedLanguage
    let appearance: AppearancePreference

    private func t(_ zh: String, _ english: String) -> String {
        L10n.t(zh, english, language: language)
    }

    private var isOn: Bool { usageCoordinator.isClaudeWebBackupOn }
    private var signedOut: Bool { usageCoordinator.claudeWebSignedOut }

    private func relative(_ date: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: StudyFormatting.localeIdentifier(for: language))
        return formatter.localizedString(for: date, relativeTo: Date())
    }

    private var statusText: String {
        guard isOn else { return t("claude.ai 备用来源：未连接", "claude.ai backup: not connected") }
        if signedOut { return t("claude.ai 尚未登录或登录已失效", "Not signed in to claude.ai") }
        if let read = usageCoordinator.claudeWebLastRead {
            return t("已连接 claude.ai · 上次读取 ", "Connected to claude.ai · last read ") + relative(read)
        }
        return t("已连接 claude.ai，Anthropic 接口读不到时会改用它", "Connected to claude.ai; used whenever Anthropic's endpoint can't answer")
    }

    private var waitText: String? {
        guard let at = usageCoordinator.claudeOAuthRetryTime() else { return nil }
        let time = at.formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(Locale(identifier: StudyFormatting.localeIdentifier(for: language))))
        return t("Anthropic 接口限流中，下次尝试：", "Anthropic's endpoint is rate limited. Next try: ") + time
    }

    private func signIn() {
        ClaudeWebSignInWindowController.shared.present(language: language, appearance: appearance) {
            Task { await usageCoordinator.connectClaudeWeb() }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: !isOn ? "globe" : (signedOut ? "exclamationmark.triangle.fill" : "checkmark.circle.fill"))
                    .foregroundStyle(!isOn ? Color.secondary : (signedOut ? Color.orange : Color.green))
                Text(statusText)
                    .font(.system(size: 11.5))
                Spacer(minLength: 8)
                if isOn {
                    Button(t("断开", "Disconnect")) {
                        Task { await usageCoordinator.disconnectClaudeWeb() }
                    }
                    .controlSize(.small)
                }
                if !isOn || signedOut {
                    Button(isOn ? t("重新登录", "Sign In Again") : t("连接 claude.ai", "Connect claude.ai")) { signIn() }
                        .controlSize(.small)
                }
            }
            if let waitText {
                Text(waitText)
                    .font(.system(size: 11))
                    .foregroundStyle(.orange)
            }
            Text(t(
                "Anthropic 的用量接口与 Claude 桌面版、Claude Code 共用一个很小的限额，常回「请求太频繁」，登录凭据也偶尔会过期。连接后，它读不到时改从 claude.ai 读 5 小时与 7 天用量。只需在 FocusIsland 里登录一次，登录信息只留在这台 Mac。",
                "Anthropic's usage endpoint shares one small limit with the Claude desktop app and Claude Code, so it often answers \"too many requests\", and its credentials sometimes expire. Once connected, the 5-hour and 7-day usage is read from claude.ai whenever it can't answer. Sign in once inside FocusIsland; the sign-in stays on this Mac."
            ))
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.leading, 28)
    }
}

/// The claude.ai sign-in window. It shares `WKWebsiteDataStore.default()` with
/// `ClaudeWebUsageProvider`, and closes by itself once claude.ai answers as signed in.
@MainActor
final class ClaudeWebSignInWindowController: NSObject, NSWindowDelegate, WKNavigationDelegate, WKUIDelegate {
    static let shared = ClaudeWebSignInWindowController()

    private var window: NSWindow?
    private var webView: WKWebView?
    private let model = Model()
    private var onComplete: (() -> Void)?
    private var language: ResolvedLanguage = .zhHans

    final class Model: ObservableObject {
        @Published var signedIn = false
    }

    private func t(_ zh: String, _ english: String) -> String {
        L10n.t(zh, english, language: language)
    }

    func present(language: ResolvedLanguage, appearance: AppearancePreference, onComplete: @escaping () -> Void) {
        self.language = language
        self.onComplete = onComplete
        model.signedIn = false
        if window == nil {
            let config = WKWebViewConfiguration()
            config.websiteDataStore = .default()
            let ucc = WKUserContentController()
            // Google's sign-in would offer a passkey dialog that cannot finish in this web view.
            ucc.addUserScript(WKUserScript(source: GeminiUsageProvider.disableWebAuthnJS, injectionTime: .atDocumentStart, forMainFrameOnly: false))
            config.userContentController = ucc
            let wv = WKWebView(frame: NSRect(x: 0, y: 0, width: 520, height: 640), configuration: config)
            wv.customUserAgent = GeminiUsageProvider.safariUserAgent
            wv.navigationDelegate = self
            wv.uiDelegate = self
            webView = wv

            let win = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 520, height: 700),
                styleMask: [.titled, .closable, .resizable],
                backing: .buffered,
                defer: false
            )
            win.minSize = NSSize(width: 440, height: 500)
            win.isReleasedWhenClosed = false
            win.delegate = self
            win.center()
            window = win
        }
        guard let window, let webView else { return }
        window.title = t("连接 claude.ai", "Connect claude.ai")
        window.appearance = appearance.nsAppearance
        window.contentView = NSHostingView(rootView: SignInContent(
            model: model,
            webView: webView,
            language: language,
            reload: { [weak self] in self?.webView?.load(URLRequest(url: ClaudeWebUsageProvider.loginURL)) },
            done: { [weak self] in self?.window?.close() }
        ))
        webView.load(URLRequest(url: ClaudeWebUsageProvider.loginURL))
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private struct SignInContent: View {
        @ObservedObject var model: Model
        let webView: WKWebView
        let language: ResolvedLanguage
        let reload: () -> Void
        let done: () -> Void

        private func t(_ zh: String, _ english: String) -> String {
            L10n.t(zh, english, language: language)
        }

        var body: some View {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: model.signedIn ? "checkmark.circle.fill" : "info.circle.fill")
                        .foregroundStyle(model.signedIn ? Color.green : Color.accentColor)
                    Text(model.signedIn
                         ? t("已登录 claude.ai，正在读取用量…", "Signed in to claude.ai. Reading usage…")
                         : t("登录 claude.ai 后会自动完成。用 Google 登录卡住时，可改用邮箱收验证码。", "Sign in to claude.ai and this finishes by itself. If Google sign-in gets stuck, use email and a code instead."))
                        .font(.system(size: 12, weight: .medium))
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    Button(t("刷新", "Reload"), action: reload)
                        .controlSize(.small)
                    Button(t("完成", "Done"), action: done)
                        .controlSize(.small)
                        .keyboardShortcut(.defaultAction)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                Divider()
                WebViewHost(webView: webView)
            }
        }
    }

    private struct WebViewHost: NSViewRepresentable {
        let webView: WKWebView
        func makeNSView(context: Context) -> WKWebView { webView }
        func updateNSView(_ nsView: WKWebView, context: Context) {}
    }

    // MARK: Sign-in detection

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard !model.signedIn, let url = webView.url, let host = url.host?.lowercased(),
              host == "claude.ai" || host.hasSuffix(".claude.ai"),
              !ClaudeWebUsageProvider.isSignInURL(url) else { return }
        Task { @MainActor [weak self] in
            guard let self else { return }
            let result = try? await webView.callAsyncJavaScript(
                ClaudeWebUsageProvider.fetchJS,
                arguments: ["path": ClaudeWebUsageProvider.organizationsPath],
                in: nil,
                contentWorld: .page
            )
            let dict = result as? [String: Any] ?? [:]
            let status = (dict["status"] as? NSNumber)?.intValue ?? 0
            let body = dict["body"] as? String ?? ""
            guard status == 200, !ClaudeWebUsageProvider.chatOrganizationIDs(fromJSON: Data(body.utf8)).isEmpty else { return }
            self.model.signedIn = true
            try? await Task.sleep(nanoseconds: 700_000_000)
            self.window?.close()
        }
    }

    /// Sign-in popups (`window.open`, `target="_blank"`) load in this same web view.
    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        if navigationAction.targetFrame == nil {
            webView.load(navigationAction.request)
        }
        return nil
    }

    func windowWillClose(_ notification: Notification) {
        // Done, the close button and the automatic close all turn the backup on; a missing
        // sign-in then shows as "sign in again" in Settings.
        webView?.stopLoading()
        let callback = onComplete
        onComplete = nil
        callback?()
    }
}
