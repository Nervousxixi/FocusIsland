import Foundation
import CoreGraphics

/// What the screen-edge panel remembers across launches (`hud_state.json`): docked edge, position
/// along that edge, free-floating origin, pin state and docked display. Decoding is the plain
/// synthesized `Codable`, so an unreadable file is backed up by `JSONFileStore` and the panel
/// falls back to its defaults — the same behaviour as when this type lived in the app target.
public struct PersistedHUDState: Codable, Equatable, Sendable {
    public var edge: DockEdge
    public var anchorRatio: CGFloat
    public var freeOriginX: CGFloat?
    public var freeOriginY: CGFloat?
    public var isPinned: Bool
    /// Display the HUD is docked to (CoreGraphics display UUID). Missing in files from 1.2.1 and
    /// earlier, which then keep the old behaviour (main / built-in display).
    public var dockScreenID: String?

    public init(
        edge: DockEdge,
        anchorRatio: CGFloat,
        freeOriginX: CGFloat?,
        freeOriginY: CGFloat?,
        isPinned: Bool,
        dockScreenID: String?
    ) {
        self.edge = edge
        self.anchorRatio = anchorRatio
        self.freeOriginX = freeOriginX
        self.freeOriginY = freeOriginY
        self.isPinned = isPinned
        self.dockScreenID = dockScreenID
    }

    /// Builds the state to save from the panel's live values.
    public init(edge: DockEdge, anchorRatio: CGFloat, freeOrigin: CGPoint?, isPinned: Bool, dockScreenID: String?) {
        self.init(
            edge: edge,
            anchorRatio: anchorRatio,
            freeOriginX: freeOrigin?.x,
            freeOriginY: freeOrigin?.y,
            isPinned: isPinned,
            dockScreenID: dockScreenID
        )
    }

    /// Anchor ratio to restore: clamped to 0...1, 0 when not finite.
    public var restoredAnchorRatio: CGFloat {
        EdgeSnapGeometry.sanitizedAnchorRatio(anchorRatio)
    }

    /// Free-floating origin to restore, or nil when either coordinate is missing or not finite
    /// (the panel then keeps its current origin).
    public var restoredFreeOrigin: CGPoint? {
        guard let x = freeOriginX, let y = freeOriginY, x.isFinite, y.isFinite else { return nil }
        return CGPoint(x: x, y: y)
    }

    /// Reads `hud_state.json`; nil when the file is missing or unreadable (an unreadable file is
    /// moved aside by `JSONFileStore` first).
    public static func load(from url: URL) -> PersistedHUDState? {
        JSONFileStore.load(PersistedHUDState.self, from: url).value
    }

    @discardableResult
    public func save(to url: URL) -> Bool {
        JSONFileStore.save(self, to: url)
    }
}
