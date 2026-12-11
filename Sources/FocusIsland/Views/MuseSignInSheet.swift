import WebKit
import AppKit
import FocusIslandCore

@MainActor
final class MuseSignInWindowController: NSWindowController, NSWindowDelegate, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
    private var onComplete: ((AIUsageSnapshot?) -> Void)?
    /// The callback of a "Done" click, held while the last page read is in flight.
    private var pendingManualCallback: ((AIUsageSnapshot?) -> Void)?
    private var webView: WKWebView?
    private var statusLabel: NSTextField?
    private var reloadButton: NSButton?
    private var doneButton: NSButton?
    /// True once usage was captured; the status line then reads "syncing" instead of the prompt.
    private var didCapture = false
    /// Reads the page text once a second while the window is open; stopped on close and capture.
    private var domPollTimer: Timer?
    private var isReadingDOM = false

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
            "① 登录 Muse 账号 → ② 点左下角 Settings › General 看到 Usage 自动同步",
            "① Sign in to Muse → ② Open Settings › General to view Usage & auto-sync"
        )
    }

    private var capturedText: String {
        text("已读取 Muse 用量！正在同步...", "Muse usage captured! Syncing…")
    }

    private var windowTitle: String {
        text("连接 Muse 账号", "Connect Muse Account")
    }

    private func applyLanguage() {
        window?.title = windowTitle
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
                contentRect: NSRect(x: 0, y: 0, width: 900, height: 680),
                styleMask: [.titled, .closable, .resizable],
                backing: .buffered,
                defer: false
            )
            win.title = windowTitle
            win.minSize = NSSize(width: 640, height: 520)
            win.contentMinSize = NSSize(width: 640, height: 520)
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

            // Tinted callout: the sign-in steps must be impossible to miss and never cut off.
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
            // First, so the Meta sign-in page never offers the passkey dialog that cannot work here.
            ucc.addUserScript(WKUserScript(source: GeminiUsageProvider.disableWebAuthnJS, injectionTime: .atDocumentStart, forMainFrameOnly: false))
            ucc.addUserScript(WKUserScript(source: MuseUsageProvider.networkInterceptorJS, injectionTime: .atDocumentStart, forMainFrameOnly: false))
            ucc.addUserScript(WKUserScript(source: MuseUsageProvider.domObserverJS, injectionTime: .atDocumentEnd, forMainFrameOnly: false))
            ucc.add(WeakScriptMessageHandler(target: self), name: MuseUsageProvider.messageHandlerName)
            ucc.add(WeakScriptMessageHandler(target: self), name: MuseUsageProvider.domMessageHandlerName)
            config.userContentController = ucc

            let wv = WKWebView(frame: NSRect(x: 0, y: 0, width: container.bounds.width, height: container.bounds.height - barHeight), configuration: config)
            wv.customUserAgent = GeminiUsageProvider.safariUserAgent
            wv.autoresizingMask = [.width, .height]
            wv.navigationDelegate = self
            wv.uiDelegate = self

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
        doneButton?.isEnabled = true
        applyLanguage()
        applyAppearance()
        webView?.load(URLRequest(url: MuseUsageProvider.usageURL))
        startDOMPolling()
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func reloadPage() {
        webView?.load(URLRequest(url: MuseUsageProvider.usageURL))
    }

    /// "Done": one last read of the live page, so usage that is on screen is delivered directly
    /// instead of being fetched again by the hidden web view.
    @objc private func finishManually() {
        stopDOMPolling()
        guard pendingManualCallback == nil else { return }
        guard let cb = onComplete else {
            close()
            return
        }
        onComplete = nil
        guard let wv = webView else {
            close()
            cb(nil)
            return
        }
        pendingManualCallback = cb
        doneButton?.isEnabled = false
        Task { @MainActor [weak self] in
            let result = try? await wv.callAsyncJavaScript(
                MuseUsageProvider.readDOMTextJS,
                arguments: [:],
                in: nil,
                contentWorld: .page
            )
            let snap = (result as? String).flatMap { MuseUsageProvider.parseDOMUsageText($0) }
            self?.completeManualFinish(snap)
        }
        // A page that does not answer must not keep the window open.
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            self?.completeManualFinish(nil)
        }
    }

    private func completeManualFinish(_ snap: AIUsageSnapshot?) {
        guard let cb = pendingManualCallback else { return }
        pendingManualCallback = nil
        doneButton?.isEnabled = true
        close()
        cb(snap)
    }

    /// OAuth popups (`window.open`, `target="_blank"`) load in this same web view.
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
        stopDOMPolling()
        // Closing via the red title-bar button after signing in should still trigger a refresh.
        guard let cb = onComplete else { return }
        onComplete = nil
        cb(nil)
    }

    // MARK: - Page text polling

    private func startDOMPolling() {
        stopDOMPolling()
        let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.readDOMOnce()
            }
        }
        timer.tolerance = 0.2
        RunLoop.main.add(timer, forMode: .common)
        domPollTimer = timer
    }

    private func stopDOMPolling() {
        domPollTimer?.invalidate()
        domPollTimer = nil
    }

    private func readDOMOnce() {
        guard domPollTimer != nil, !didCapture, !isReadingDOM, onComplete != nil, let wv = webView else { return }
        isReadingDOM = true
        Task { @MainActor [weak self] in
            let result = try? await wv.callAsyncJavaScript(
                MuseUsageProvider.readDOMTextJS,
                arguments: [:],
                in: nil,
                contentWorld: .page
            )
            guard let self else { return }
            self.isReadingDOM = false
            guard let text = result as? String, let snap = MuseUsageProvider.parseDOMUsageText(text) else { return }
            self.deliver(snap)
        }
    }

    /// Usage was read (from the page text or one of its network replies): show it, then close.
    private func deliver(_ snap: AIUsageSnapshot) {
        guard !didCapture, let cb = onComplete else { return }
        didCapture = true
        onComplete = nil
        stopDOMPolling()
        statusLabel?.stringValue = capturedText
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            self?.close()
            cb(snap)
        }
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? String else { return }
        let snap: AIUsageSnapshot?
        switch message.name {
        case MuseUsageProvider.messageHandlerName:
            snap = MuseUsageProvider.parseNetworkResponse(Data(body.utf8))
        case MuseUsageProvider.domMessageHandlerName:
            snap = MuseUsageProvider.parseDOMUsageText(body)
        default:
            snap = nil
        }
        if let snap {
            deliver(snap)
        }
    }
}
