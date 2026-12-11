import AppKit
import WebKit

/// Gives a usage-reading web view a window WebKit counts as visible.
///
/// WebKit treats a page whose web view is in no window (or in an offscreen or covered one) as
/// hidden: `document.visibilityState` is "hidden", timers slow to a few a second and
/// `requestAnimationFrame` stops. Muse's app then never rendered its Settings › Usage block, so a
/// read that worked right after signing in (in the visible sign-in window) failed a few minutes
/// later and the card asked to connect again. A transparent, click-through window on the screen is
/// visible to WebKit while showing nothing, so the page runs at full speed while it is read.
///
/// The window is only ordered in while a read runs, and it never takes clicks, focus or a place in
/// the window cycle, Mission Control or the Windows menu.
@MainActor
public final class HiddenWebViewHost {
    private var window: NSWindow?

    public init() {}

    /// Puts `webView` in the transparent window, in front on the main screen.
    public func show(_ webView: WKWebView) {
        let window = self.window ?? Self.makeWindow()
        self.window = window
        let screen = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? .zero
        let size = webView.frame.size
        window.setFrame(NSRect(x: screen.minX, y: screen.minY, width: size.width, height: size.height), display: false)
        if window.contentView !== webView {
            window.contentView = webView
        }
        window.orderFrontRegardless()
    }

    /// Takes the window off screen; the web view stays in it for the next read.
    public func hide() {
        window?.orderOut(nil)
    }

    /// Drops the window and the web view it held.
    public func tearDown() {
        window?.orderOut(nil)
        window?.contentView = nil
        window = nil
    }

    private static func makeWindow() -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 10, height: 10), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        // Fully transparent and click-through: nothing to see, nothing to hit.
        window.alphaValue = 0
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        // Above normal windows, so it is never covered (a covered window reads as hidden again).
        window.level = .statusBar
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        window.isExcludedFromWindowsMenu = true
        window.sharingType = .none
        return window
    }
}
