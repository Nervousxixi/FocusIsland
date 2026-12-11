import WebKit
import AppKit
import FocusIslandCore

@MainActor
final class GeminiSignInWindowController: NSWindowController, NSWindowDelegate, WKNavigationDelegate, WKScriptMessageHandler {
    private var onComplete: ((AIUsageSnapshot?) -> Void)?
    private var webView: WKWebView?
    private var statusLabel: NSTextField?
    private var reloadButton: NSButton?
    private var doneButton: NSButton?
    /// True once usage was captured; the status line then reads "syncing" instead of the prompt.
    private var didCapture = false

    /// Set by the coordinator; the open window follows a language switch immediately.
    var language: ResolvedLanguage = .zhHans {
        didSet { if oldValue != language { applyLanguage() } }
    }

    /// Set by the coordinator; keeps the window chrome aligned with the in-app Light / Dark setting.
    var appearancePreference: AppearancePreference = .system {
        didSet { if oldValue != appearancePreference { applyAppearance() } }
    }

    private func text(_ zh: String, _ en: String) -> String {
        L10n.t(zh, en, language: language)
    }

    /// Tinted callout around the status line; its layer colors are re-resolved in `applyAppearance()`.
    private var bannerView: NSView?

    private var promptText: String {
        text(
            "登录 Google 后自动同步 · 若遇 Passkey / 蓝牙报错，请点左下角 Try another way",
            "Sign in to Google to auto-sync · If Passkey fails, click Try another way"
        )
    }

    private var capturedText: String {
        text("已读取 Gemini 用量！正在同步...", "Gemini usage captured! Syncing…")
    }

    private func applyLanguage() {
        window?.title = text("连接 Gemini 账号", "Connect Gemini Account")
        reloadButton?.title = text("刷新", "Reload")
        doneButton?.title = text("完成并读取", "Done")
        statusLabel?.stringValue = didCapture ? capturedText : promptText
        statusLabel?.toolTip = statusLabel?.stringValue
    }

    private func applyAppearance() {
        window?.appearance = appearancePreference.nsAppearance
        // Layer colors are plain CGColors: resolve them again for the appearance now in effect.
        guard let banner = bannerView else { return }
        let refresh = {
            banner.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.12).cgColor
            banner.layer?.borderColor = NSColor.controlAccentColor.withAlphaComponent(0.32).cgColor
        }
        if let appearance = window?.effectiveAppearance {
            appearance.performAsCurrentDrawingAppearance(refresh)
        } else {
            refresh()
        }
    }

    func present(onComplete: @escaping (AIUsageSnapshot?) -> Void) {
        self.onComplete = onComplete
        if window == nil {
            let win = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 520, height: 680),
                styleMask: [.titled, .closable, .resizable],
                backing: .buffered,
                defer: false
            )
            win.title = text("连接 Gemini 账号", "Connect Gemini Account")
            win.minSize = NSSize(width: 440, height: 500)
            win.contentMinSize = NSSize(width: 440, height: 500)
            win.delegate = self
            win.center()
            win.isReleasedWhenClosed = false

            let container = NSView(frame: win.contentView?.bounds ?? .zero)
            container.autoresizingMask = [.width, .height]

            // Top toolbar
            let barHeight: CGFloat = 58
            let toolbar = NSVisualEffectView(frame: NSRect(x: 0, y: container.bounds.height - barHeight, width: container.bounds.width, height: barHeight))
            toolbar.material = .headerView
            toolbar.autoresizingMask = [.width, .minYMargin]

            // Tinted callout: the sign-in hint must be impossible to miss and never cut off.
            let banner = NSView()
            banner.wantsLayer = true
            banner.layer?.cornerRadius = 8
            banner.layer?.borderWidth = 1
            banner.translatesAutoresizingMaskIntoConstraints = false

            let icon = NSImageView()
            icon.image = NSImage(systemSymbolName: "info.circle.fill", accessibilityDescription: nil)
            icon.contentTintColor = .controlAccentColor
            icon.imageScaling = .scaleProportionallyUpOrDown
            icon.translatesAutoresizingMaskIntoConstraints = false

            let label = NSTextField(wrappingLabelWithString: promptText)
            label.font = .systemFont(ofSize: 12.5, weight: .medium)
            label.textColor = .labelColor
            label.maximumNumberOfLines = 2
            label.lineBreakMode = .byWordWrapping
            label.isSelectable = false
            label.toolTip = promptText
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            label.setContentHuggingPriority(.defaultLow, for: .horizontal)
            label.translatesAutoresizingMaskIntoConstraints = false

            banner.addSubview(icon)
            banner.addSubview(label)

            let reloadBtn = NSButton(title: text("刷新", "Reload"), target: self, action: #selector(reloadPage))
            reloadBtn.bezelStyle = .rounded
            reloadBtn.controlSize = .small
            reloadBtn.setContentHuggingPriority(.required, for: .horizontal)
            reloadBtn.setContentCompressionResistancePriority(.required, for: .horizontal)
            reloadBtn.translatesAutoresizingMaskIntoConstraints = false

            let doneBtn = NSButton(title: text("完成并读取", "Done"), target: self, action: #selector(finishManually))
            doneBtn.bezelStyle = .rounded
            doneBtn.controlSize = .small
            doneBtn.bezelColor = .controlAccentColor
            doneBtn.setContentHuggingPriority(.required, for: .horizontal)
            doneBtn.setContentCompressionResistancePriority(.required, for: .horizontal)
            doneBtn.translatesAutoresizingMaskIntoConstraints = false

            // Hairline under the toolbar, separating it from the web page.
            let hairline = NSBox()
            hairline.boxType = .separator
            hairline.translatesAutoresizingMaskIntoConstraints = false

            toolbar.addSubview(banner)
            toolbar.addSubview(reloadBtn)
            toolbar.addSubview(doneBtn)
            toolbar.addSubview(hairline)

            NSLayoutConstraint.activate([
                banner.leadingAnchor.constraint(equalTo: toolbar.leadingAnchor, constant: 12),
                banner.centerYAnchor.constraint(equalTo: toolbar.centerYAnchor),
                banner.trailingAnchor.constraint(equalTo: reloadBtn.leadingAnchor, constant: -10),
                banner.topAnchor.constraint(greaterThanOrEqualTo: toolbar.topAnchor, constant: 6),
                banner.bottomAnchor.constraint(lessThanOrEqualTo: toolbar.bottomAnchor, constant: -6),

                icon.leadingAnchor.constraint(equalTo: banner.leadingAnchor, constant: 10),
                icon.centerYAnchor.constraint(equalTo: banner.centerYAnchor),
                icon.widthAnchor.constraint(equalToConstant: 15),
                icon.heightAnchor.constraint(equalToConstant: 15),

                label.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 7),
                label.trailingAnchor.constraint(equalTo: banner.trailingAnchor, constant: -10),
                label.topAnchor.constraint(equalTo: banner.topAnchor, constant: 5),
                label.bottomAnchor.constraint(equalTo: banner.bottomAnchor, constant: -5),

                reloadBtn.trailingAnchor.constraint(equalTo: doneBtn.leadingAnchor, constant: -6),
                reloadBtn.centerYAnchor.constraint(equalTo: toolbar.centerYAnchor),

                doneBtn.trailingAnchor.constraint(equalTo: toolbar.trailingAnchor, constant: -12),
                doneBtn.centerYAnchor.constraint(equalTo: toolbar.centerYAnchor),

                hairline.leadingAnchor.constraint(equalTo: toolbar.leadingAnchor),
                hairline.trailingAnchor.constraint(equalTo: toolbar.trailingAnchor),
                hairline.bottomAnchor.constraint(equalTo: toolbar.bottomAnchor),
                hairline.heightAnchor.constraint(equalToConstant: 1)
            ])

            let config = WKWebViewConfiguration()
            config.websiteDataStore = .default()
            let ucc = WKUserContentController()
            // First, so the Google sign-in page never offers the passkey dialog that cannot work here.
            let webAuthnScript = WKUserScript(source: GeminiUsageProvider.disableWebAuthnJS, injectionTime: .atDocumentStart, forMainFrameOnly: false)
            ucc.addUserScript(webAuthnScript)
            let script = WKUserScript(source: GeminiUsageProvider.networkInterceptorJS, injectionTime: .atDocumentStart, forMainFrameOnly: false)
            ucc.addUserScript(script)
            ucc.add(WeakScriptMessageHandler(target: self), name: GeminiUsageProvider.messageHandlerName)
            config.userContentController = ucc

            let wv = WKWebView(frame: NSRect(x: 0, y: 0, width: container.bounds.width, height: container.bounds.height - barHeight), configuration: config)
            wv.customUserAgent = GeminiUsageProvider.safariUserAgent
            wv.autoresizingMask = [.width, .height]
            wv.navigationDelegate = self

            container.addSubview(wv)
            container.addSubview(toolbar)
            win.contentView = container

            self.webView = wv
            self.statusLabel = label
            self.bannerView = banner
            self.reloadButton = reloadBtn
            self.doneButton = doneBtn
            self.window = win
        }

        didCapture = false
        applyLanguage()
        applyAppearance()
        webView?.load(URLRequest(url: GeminiUsageProvider.usageURL))
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func reloadPage() {
        webView?.load(URLRequest(url: GeminiUsageProvider.usageURL))
    }

    @objc private func finishManually() {
        let cb = onComplete
        onComplete = nil
        close()
        cb?(nil)
    }

    func windowWillClose(_ notification: Notification) {
        // Closing via the red title-bar button after signing in should still trigger a refresh.
        guard let cb = onComplete else { return }
        onComplete = nil
        cb(nil)
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == GeminiUsageProvider.messageHandlerName,
              let body = message.body as? String,
              let data = body.data(using: .utf8),
              let snap = try? GeminiUsageProvider.parseGraphQLResponse(data) else {
            return
        }
        didCapture = true
        statusLabel?.stringValue = capturedText
        let cb = onComplete
        onComplete = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            self?.close()
            cb?(snap)
        }
    }
}
