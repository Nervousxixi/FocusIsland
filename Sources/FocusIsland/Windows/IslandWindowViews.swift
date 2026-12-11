import AppKit
import SwiftUI

/// AppKit building blocks for the island windows owned by `DynamicIslandPanelController`.

final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }
}

final class NonActivatingPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// Root view of the island canvas.
/// - Outside the active pill/card: transparent to clicks.
/// - Collapsed/hidden: takes the click itself (first click included, even with another app in front),
///   so expanding never depends on SwiftUI gesture recognition in a non-key panel.
/// - Card showing: forwards to the SwiftUI content.
final class PassThroughIslandView: NSView {
    var activeHitRectProvider: (() -> CGRect)?
    var isCollapsedProvider: (() -> Bool)?
    var onPrimaryClick: (() -> Void)?
    var onQuickToggle: (() -> Void)?
    var onContextMenu: (() -> Void)?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let rect = activeHitRectProvider?(), rect.contains(point) else {
            return nil
        }
        if isCollapsedProvider?() == true {
            return self
        }
        return super.hitTest(point)
    }

    override func mouseDown(with event: NSEvent) {
        guard isCollapsedProvider?() == true else {
            super.mouseDown(with: event)
            return
        }
        if event.modifierFlags.contains(.option) {
            onQuickToggle?()
        } else {
            onPrimaryClick?()
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        guard isCollapsedProvider?() == true else {
            super.rightMouseDown(with: event)
            return
        }
        onContextMenu?()
    }
}

/// Tight invisible hit panel sized strictly to the collapsed island / secondary bubble.
/// Always accepts mouse/touch events (`ignoresMouseEvents = false`) so the very first
/// touchscreen tap or mouse click arrives immediately without waiting for `mouseMoved`.
final class CollapsedHitView: NSView {
    var onPressDown: ((CGPoint, Bool) -> Void)?
    var onPressUp: ((CGPoint) -> Void)?
    var onRightClick: ((CGPoint) -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.withAlphaComponent(0.005).cgColor
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func mouseDown(with event: NSEvent) {
        let pt = DynamicIslandPanelController.screenPoint(of: event)
        onPressDown?(pt, event.modifierFlags.contains(.option))
    }

    override func mouseUp(with event: NSEvent) {
        let pt = DynamicIslandPanelController.screenPoint(of: event)
        onPressUp?(pt)
    }

    override func rightMouseDown(with event: NSEvent) {
        let pt = DynamicIslandPanelController.screenPoint(of: event)
        onRightClick?(pt)
    }
}

/// Full-screen invisible dismiss backdrop placed directly below the open island card so any
/// outside finger tap or mouse click collapses the card immediately (matching Apple's MenuBarAgent).
final class DismissBackdropView: NSView {
    var onDismissTap: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.withAlphaComponent(0.002).cgColor
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func mouseDown(with event: NSEvent) {
        onDismissTap?()
    }

    override func rightMouseDown(with event: NSEvent) {
        onDismissTap?()
    }
}
