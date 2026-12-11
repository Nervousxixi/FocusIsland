import Foundation
import CoreGraphics

extension EdgeSnapGeometry {
    /// Which of the connected displays a docked HUD belongs on: the one it was docked to, when it
    /// is connected; nil (use the default display) when it is not, or when nothing was saved.
    public static func dockScreenIndex(savedID: String?, screenIDs: [String?]) -> Int? {
        guard let savedID else { return nil }
        return screenIDs.firstIndex(where: { $0 == savedID })
    }
}

public enum DockEdge: String, Codable, Equatable, Sendable {
    case none
    case left
    case right
    case bottomLeft
    case topLeft
    case bottomRight
    case topRight

    public var isDocked: Bool {
        self != .none
    }

    public var isLeftSide: Bool {
        switch self {
        case .left, .bottomLeft, .topLeft: return true
        default: return false
        }
    }
}

public struct EdgeSnapGeometry {
    public static let defaultSnapThreshold: CGFloat = 24
    public static let stripThickness: CGFloat = 3
    public static let stripLength: CGFloat = 60
    public static let hitZoneThickness: CGFloat = 16
    public static let hitZoneLength: CGFloat = 76

    /// Determines whether a dragged card frame should magnetically snap to a screen edge,
    /// or remain free-floating (`DockEdge.none`).
    public static func evaluateSnap(
        windowFrame: CGRect,
        visibleFrame: CGRect,
        snapThreshold: CGFloat = defaultSnapThreshold
    ) -> DockEdge {
        let nearLeft = abs(windowFrame.minX - visibleFrame.minX) <= snapThreshold
        let nearRight = abs(windowFrame.maxX - visibleFrame.maxX) <= snapThreshold
        let nearBottom = abs(windowFrame.minY - visibleFrame.minY) <= snapThreshold
        let nearTop = abs(windowFrame.maxY - visibleFrame.maxY) <= snapThreshold

        if nearLeft && nearBottom { return .bottomLeft }
        if nearLeft && nearTop { return .topLeft }
        if nearRight && nearBottom { return .bottomRight }
        if nearRight && nearTop { return .topRight }
        if nearLeft { return .left }
        if nearRight { return .right }
        return .none
    }

    /// Normalized vertical anchor ratio (0 = bottom, 1 = top) along the docked edge.
    public static func verticalAnchorRatio(for windowFrame: CGRect, visibleFrame: CGRect) -> CGFloat {
        let usable = max(1, visibleFrame.height - windowFrame.height)
        let ratio = (windowFrame.minY - visibleFrame.minY) / usable
        return min(max(ratio, 0), 1)
    }

    /// A saved ratio read back from disk may be anything; NaN would otherwise reach `setFrame`.
    public static func sanitizedAnchorRatio(_ ratio: CGFloat) -> CGFloat {
        guard ratio.isFinite else { return 0 }
        return min(max(ratio, 0), 1)
    }

    /// Where to put a free-floating card whose saved origin may no longer be on any screen
    /// (external display unplugged, resolution changed).
    ///
    /// If the card's center is still on one of `visibleFrames` the origin is returned unchanged,
    /// so a card the user placed is never nudged. Otherwise it is moved fully inside `fallback`.
    public static func relocatedFreeOrigin(
        _ origin: CGPoint,
        cardSize: CGSize,
        visibleFrames: [CGRect],
        fallback: CGRect
    ) -> CGPoint {
        if origin.x.isFinite, origin.y.isFinite {
            let center = CGPoint(x: origin.x + cardSize.width * 0.5, y: origin.y + cardSize.height * 0.5)
            if visibleFrames.contains(where: { $0.contains(center) }) {
                return origin
            }
        }
        let x = origin.x.isFinite ? origin.x : fallback.minX
        let y = origin.y.isFinite ? origin.y : fallback.minY
        let maxX = max(fallback.minX, fallback.maxX - cardSize.width)
        let maxY = max(fallback.minY, fallback.maxY - cardSize.height)
        return CGPoint(x: min(max(x, fallback.minX), maxX), y: min(max(y, fallback.minY), maxY))
    }

    /// Returns the transparent hover hit-zone frame along the docked edge (default 3pt strip).
    public static func collapsedHitZoneFrame(
        edge: DockEdge,
        anchorRatio: CGFloat,
        visibleFrame: CGRect
    ) -> CGRect {
        edgeAttachedFrame(
            edge: edge,
            anchorRatio: anchorRatio,
            size: CGSize(width: hitZoneThickness, height: hitZoneLength),
            visibleFrame: visibleFrame
        )
    }

    /// A frame of `size` flush against the docked edge, 12pt clear of the top and bottom of
    /// `visibleFrame`. Corner edges pin it to the bottom / top; plain `.left` / `.right` place it
    /// by `anchorRatio` (0 = bottom, 1 = top).
    public static func edgeAttachedFrame(
        edge: DockEdge,
        anchorRatio: CGFloat,
        size: CGSize,
        visibleFrame: CGRect
    ) -> CGRect {
        let clampedRatio = sanitizedAnchorRatio(anchorRatio)
        let y: CGFloat
        switch edge {
        case .bottomLeft, .bottomRight:
            y = visibleFrame.minY + 12
        case .topLeft, .topRight:
            y = visibleFrame.maxY - size.height - 12
        case .left, .right:
            let minY = visibleFrame.minY + 12
            let maxY = max(minY, visibleFrame.maxY - size.height - 12)
            y = minY + (maxY - minY) * clampedRatio
        case .none:
            y = visibleFrame.minY + 12
        }

        let x: CGFloat = edge.isLeftSide
            ? visibleFrame.minX
            : visibleFrame.maxX - size.width

        return CGRect(x: x, y: y, width: size.width, height: size.height)
    }

    // MARK: - Custom strip width

    public static let stripWidthRange: ClosedRange<CGFloat> = 2...10

    /// A strip width inside `2...10`; anything not finite becomes the 3pt default.
    public static func clampedStripWidth(_ width: CGFloat) -> CGFloat {
        guard width.isFinite else { return stripThickness }
        return min(max(width, stripWidthRange.lowerBound), stripWidthRange.upperBound)
    }

    /// Hover hit-zone thickness for a strip of `width`: never thinner than the classic 16pt, and
    /// 13pt wider than the strip so a wide strip keeps the same forgiving margin.
    public static func stripHitZoneThickness(forStripWidth width: CGFloat) -> CGFloat {
        max(hitZoneThickness, clampedStripWidth(width) + 13)
    }

    /// The hover hit-zone frame for a strip of a custom width.
    public static func collapsedHitZoneFrame(
        edge: DockEdge,
        anchorRatio: CGFloat,
        visibleFrame: CGRect,
        stripWidth: CGFloat
    ) -> CGRect {
        edgeAttachedFrame(
            edge: edge,
            anchorRatio: anchorRatio,
            size: CGSize(width: stripHitZoneThickness(forStripWidth: stripWidth), height: hitZoneLength),
            visibleFrame: visibleFrame
        )
    }

    /// The saved vertical position (0 = bottom, 1 = top) a docked edge stands for: corner edges
    /// are pinned, plain edges follow the anchor ratio.
    public static func verticalPosition(edge: DockEdge, anchorRatio: CGFloat) -> Double {
        switch edge {
        case .bottomLeft, .bottomRight: return 0
        case .topLeft, .topRight: return 1
        case .left, .right, .none: return Double(sanitizedAnchorRatio(anchorRatio))
        }
    }

    // MARK: - Side glass dock

    /// Width of the dock's frame on the screen edge.
    public static let sideDockWidth: CGFloat = 58
    /// Width of the frosted tab drawn inside it.
    public static let sideDockShapeWidth: CGFloat = 56
    /// Width of the window holding the dock: the dock plus room for its shadow.
    public static let sideDockPanelWidth: CGFloat = 64
    public static let sideDockBadgeDiameter: CGFloat = 34
    /// One platform: a 34pt ring, a 2pt gap and a 12pt percent label.
    public static let sideDockItemHeight: CGFloat = 48
    public static let sideDockItemSpacing: CGFloat = 8
    public static let sideDockVerticalPadding: CGFloat = 10
    /// Radius of the concave fillets that melt the tab into the screen edge, above and below it.
    public static let sideDockFilletRadius: CGFloat = 10
    public static let sideDockMaxPlatforms = 6

    /// The number of platform rings the dock shows for `count` platforms (`0...6`; 0 while the
    /// usage module is off and only the badge remains).
    public static func clampedSideDockPlatformCount(_ count: Int) -> Int {
        min(max(count, 0), sideDockMaxPlatforms)
    }

    /// Dock height: fillets + padding + the top badge + one item per platform.
    public static func sideDockHeight(platformCount: Int) -> CGFloat {
        let count = CGFloat(clampedSideDockPlatformCount(platformCount))
        return 2 * (sideDockFilletRadius + sideDockVerticalPadding)
            + sideDockBadgeDiameter
            + count * (sideDockItemSpacing + sideDockItemHeight)
    }

    private static var sideDockItemsTop: CGFloat {
        sideDockFilletRadius + sideDockVerticalPadding + sideDockBadgeDiameter
    }

    /// Distance from the dock's top edge to the centre of platform ring `index`.
    public static func sideDockItemMidY(index: Int) -> CGFloat {
        let i = CGFloat(max(index, 0))
        return sideDockItemsTop
            + (i + 1) * sideDockItemSpacing
            + i * sideDockItemHeight
            + sideDockBadgeDiameter * 0.5
    }

    /// Which platform ring a pointer `distance` below the dock's top edge is over; nil over the
    /// badge, the fillets or the padding. Each item also owns half the spacing above and below it.
    public static func sideDockItemIndex(atDistanceFromTop distance: CGFloat, platformCount: Int) -> Int? {
        let count = clampedSideDockPlatformCount(platformCount)
        let start = sideDockItemsTop + sideDockItemSpacing * 0.5
        guard count > 0, distance.isFinite, distance >= start else { return nil }
        let index = Int((distance - start) / (sideDockItemHeight + sideDockItemSpacing))
        return index < count ? index : nil
    }

    /// The side glass dock's frame on the docked edge.
    public static func sideDockFrame(
        edge: DockEdge,
        anchorRatio: CGFloat,
        platformCount: Int,
        visibleFrame: CGRect,
        width: CGFloat = sideDockWidth
    ) -> CGRect {
        edgeAttachedFrame(
            edge: edge,
            anchorRatio: anchorRatio,
            size: CGSize(width: width, height: sideDockHeight(platformCount: platformCount)),
            visibleFrame: visibleFrame
        )
    }

    /// Width of the window left on the edge while the side glass dock is tucked away: the strip
    /// plus a little room so the pointer finds it.
    public static let sideDockTuckedWidth: CGFloat = 8
    /// Width of the alert-colored strip drawn while the dock is tucked away.
    public static let sideDockTuckedStripWidth: CGFloat = 4

    /// The tucked dock's frame, flush with its screen edge and centred on the dock. Given a
    /// `height` (the strip's own, see `sideDockTuckedWindowHeight`), only that stretch of the edge
    /// slides the dock back out, so a short strip no longer reacts where a long one used to be.
    public static func sideDockTuckedFrame(
        dockFrame: CGRect,
        isLeftSide: Bool,
        visibleFrame: CGRect,
        width: CGFloat = sideDockTuckedWidth,
        height: CGFloat? = nil
    ) -> CGRect {
        let x = isLeftSide ? visibleFrame.minX : visibleFrame.maxX - width
        guard let height, height.isFinite, height > 0, height < dockFrame.height else {
            return CGRect(x: x, y: dockFrame.minY, width: width, height: dockFrame.height)
        }
        return CGRect(x: x, y: (dockFrame.midY - height / 2).rounded(), width: width, height: height.rounded(.up))
    }

    /// The drawn strip's length: a share of the dock's height, never under 36 pt.
    public static func sideDockTuckedStripLength(dockHeight: CGFloat, fraction: Double) -> CGFloat {
        let f = fraction.isFinite ? min(max(fraction, 0.1), 1) : 0.6
        let h = dockHeight.isFinite ? max(dockHeight, 0) : 0
        return max(36, h * CGFloat(f))
    }

    /// The tucked window's height: the strip plus a few points for its shadow or glow, at most
    /// the dock's height. This is also the stretch of edge that brings the dock back.
    public static func sideDockTuckedWindowHeight(dockHeight: CGFloat, fraction: Double) -> CGFloat {
        let h = dockHeight.isFinite ? max(dockHeight, 0) : 0
        return min(h, sideDockTuckedStripLength(dockHeight: h, fraction: fraction) + 8)
    }

    /// How far the glass handle, the segments and the hairline sit off the screen edge.
    public static let tuckedStripInset: CGFloat = 2.5

    /// The tucked window's width for a strip style and size: room for what is drawn (and its
    /// shadow or glow) and no more, so it never blocks clicks beside the edge.
    public static func sideDockTuckedWidth(style: TuckedStripStyle, size: TuckedStripSize) -> CGFloat {
        sideDockTuckedWidth(style: style, thickness: CGFloat(size.thickness(for: style)))
    }

    public static func sideDockTuckedWidth(style: TuckedStripStyle, thickness: CGFloat) -> CGFloat {
        let t = thickness.isFinite ? min(max(thickness, 1), 10) : 4.5
        switch style {
        case .edgeGlow: return 16
        case .classic: return max(sideDockTuckedWidth, (t + 4).rounded(.up))
        case .hairline, .glassHandle, .segments: return max(sideDockTuckedWidth, (tuckedStripInset + t + 4).rounded(.up))
        }
    }

    /// The dashboard frame when it is opened from the side glass dock: flush with the docked edge
    /// and top-aligned with the dock, so the pointer that clicked the badge is inside it.
    public static func sideDockExpandedHUDFrame(
        dockFrame: CGRect,
        edge: DockEdge,
        cardSize: CGSize,
        visibleFrame: CGRect
    ) -> CGRect {
        let margin: CGFloat = 10
        let x: CGFloat = edge.isLeftSide ? visibleFrame.minX : visibleFrame.maxX - cardSize.width
        let rawY = dockFrame.maxY - cardSize.height
        let y = min(max(rawY, visibleFrame.minY + margin), visibleFrame.maxY - cardSize.height - margin)
        return CGRect(x: x, y: y, width: cardSize.width, height: cardSize.height)
    }

    /// While the window is the dashboard's size (opening from, or folding back into, the side glass
    /// dock), the dock is drawn this far below the window's top so it sits exactly on its own frame.
    public static func sideDockTopInset(windowFrame: CGRect, dockFrame: CGRect) -> CGFloat {
        let inset = windowFrame.maxY - dockFrame.maxY
        return inset.isFinite ? max(0, inset) : 0
    }

    /// The platform detail card's frame: on the inner side of the dock, centred on the hovered
    /// ring (`itemMidY`, screen coordinates) and kept inside `visibleFrame`.
    public static func sideDetailCardFrame(
        dockFrame: CGRect,
        itemMidY: CGFloat,
        cardSize: CGSize,
        isLeftSide: Bool,
        visibleFrame: CGRect,
        gap: CGFloat = 0,
        margin: CGFloat = 8
    ) -> CGRect {
        let x: CGFloat = isLeftSide ? dockFrame.maxX + gap : dockFrame.minX - gap - cardSize.width
        let minY = visibleFrame.minY + margin
        let maxY = max(minY, visibleFrame.maxY - cardSize.height - margin)
        let rawY = itemMidY.isFinite ? itemMidY - cardSize.height * 0.5 : minY
        return CGRect(x: x, y: min(max(rawY, minY), maxY), width: cardSize.width, height: cardSize.height)
    }

    /// Distance from the detail card's top edge to where its pointer should sit so it still aims
    /// at the hovered ring after the card was clamped to the screen; kept `inset` clear of the
    /// card's corners.
    public static func sideDetailPointerOffset(cardFrame: CGRect, itemMidY: CGFloat, inset: CGFloat = 30) -> CGFloat {
        let upper = max(inset, cardFrame.height - inset)
        guard itemMidY.isFinite else { return min(max(cardFrame.height * 0.5, inset), upper) }
        return min(max(cardFrame.maxY - itemMidY, inset), upper)
    }

    /// Returns the expanded card frame anchored cleanly inside `visibleFrame`.
    public static let expandedHUDWidth: CGFloat = 356
    public static let expandedHUDHeightRange: ClosedRange<CGFloat> = 200...600

    /// Fits the floating HUD panel height to the measured dashboard content so single-module
    /// layouts do not leave a tall transparent hit-blocking band above the card.
    public static func clampedExpandedHUDSize(measuredHeight: CGFloat) -> CGSize {
        let height: CGFloat
        if measuredHeight.isFinite {
            height = min(max(measuredHeight.rounded(.up), expandedHUDHeightRange.lowerBound), expandedHUDHeightRange.upperBound)
        } else {
            height = 540
        }
        return CGSize(width: expandedHUDWidth, height: height)
    }

    public static func expandedHUDFrame(
        edge: DockEdge,
        anchorRatio: CGFloat,
        cardSize: CGSize,
        visibleFrame: CGRect
    ) -> CGRect {
        let hit = collapsedHitZoneFrame(edge: edge, anchorRatio: anchorRatio, visibleFrame: visibleFrame)
        let margin: CGFloat = 10

        let x: CGFloat = edge.isLeftSide
            ? visibleFrame.minX + margin
            : visibleFrame.maxX - cardSize.width - margin

        let rawY: CGFloat
        switch edge {
        case .bottomLeft, .bottomRight:
            rawY = visibleFrame.minY + margin
        case .topLeft, .topRight:
            rawY = visibleFrame.maxY - cardSize.height - margin
        default:
            rawY = hit.midY - cardSize.height * 0.5
        }

        let clampedY = min(
            max(rawY, visibleFrame.minY + margin),
            visibleFrame.maxY - cardSize.height - margin
        )

        return CGRect(x: x, y: clampedY, width: cardSize.width, height: cardSize.height)
    }
}
