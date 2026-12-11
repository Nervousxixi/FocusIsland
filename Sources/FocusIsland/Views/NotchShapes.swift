import SwiftUI

/// Classic MacBook Pro Notch silhouette with outward concave top fillets that melt into
/// the screen bezel at `y = 0`, and smooth convex bottom corners.
struct AppleNotchShape: Shape {
    var topCornerRadius: CGFloat
    var bottomCornerRadius: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(topCornerRadius, bottomCornerRadius) }
        set {
            topCornerRadius = newValue.first
            bottomCornerRadius = newValue.second
        }
    }

    func path(in rect: CGRect) -> Path {
        let topR = min(max(topCornerRadius, 0), rect.width * 0.25, rect.height * 0.45)
        let botR = min(max(bottomCornerRadius, 0), max(0, rect.width * 0.5 - topR), max(0, rect.height - topR))

        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addQuadCurve(
            to: CGPoint(x: rect.minX + topR, y: rect.minY + topR),
            control: CGPoint(x: rect.minX + topR, y: rect.minY)
        )
        path.addLine(to: CGPoint(x: rect.minX + topR, y: rect.maxY - botR))
        path.addQuadCurve(
            to: CGPoint(x: rect.minX + topR + botR, y: rect.maxY),
            control: CGPoint(x: rect.minX + topR, y: rect.maxY)
        )
        path.addLine(to: CGPoint(x: rect.maxX - topR - botR, y: rect.maxY))
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX - topR, y: rect.maxY - botR),
            control: CGPoint(x: rect.maxX - topR, y: rect.maxY)
        )
        path.addLine(to: CGPoint(x: rect.maxX - topR, y: rect.minY + topR))
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX, y: rect.minY),
            control: CGPoint(x: rect.maxX - topR, y: rect.minY)
        )
        path.closeSubpath()
        return path
    }
}

/// Open visible contour of `AppleNotchShape` (left bezel ear -> bottom under notch -> right bezel ear)
/// so `.trim(from: 0, to: fraction)` renders a proportional glowing progress bar along the notch.
///
/// Insettable so a stroke can be drawn fully inside `AppleNotchShape` when the view is clipped to
/// it. An inset moves the two sides and the bottom inward and tightens the bottom corners to stay
/// concentric. The top stays on the screen edge: the concave top corners end in a thin cusp along
/// that edge, where a stroke simply tapers out.
struct NotchPerimeterProgressShape: InsettableShape {
    var topCornerRadius: CGFloat
    var bottomCornerRadius: CGFloat
    var insetAmount: CGFloat = 0

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(topCornerRadius, bottomCornerRadius) }
        set {
            topCornerRadius = newValue.first
            bottomCornerRadius = newValue.second
        }
    }

    func inset(by amount: CGFloat) -> NotchPerimeterProgressShape {
        var copy = self
        copy.insetAmount += amount
        return copy
    }

    func path(in fullRect: CGRect) -> Path {
        // Corner radii are resolved against the full rect, exactly as `AppleNotchShape` does, so
        // the inset contour stays parallel to the clip outline.
        let topR = min(max(topCornerRadius, 0), fullRect.width * 0.25, fullRect.height * 0.45)
        let outerBotR = min(max(bottomCornerRadius, 0), max(0, fullRect.width * 0.5 - topR), max(0, fullRect.height - topR))
        let inset = min(max(insetAmount, 0), max(0, fullRect.width * 0.5 - topR), max(0, fullRect.height - topR))
        let botR = max(outerBotR - inset, 0)
        let rect = CGRect(
            x: fullRect.minX + inset,
            y: fullRect.minY,
            width: fullRect.width - inset * 2,
            height: fullRect.height - inset
        )

        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addQuadCurve(
            to: CGPoint(x: rect.minX + topR, y: rect.minY + topR),
            control: CGPoint(x: rect.minX + topR, y: rect.minY)
        )
        path.addLine(to: CGPoint(x: rect.minX + topR, y: rect.maxY - botR))
        path.addQuadCurve(
            to: CGPoint(x: rect.minX + topR + botR, y: rect.maxY),
            control: CGPoint(x: rect.minX + topR, y: rect.maxY)
        )
        path.addLine(to: CGPoint(x: rect.maxX - topR - botR, y: rect.maxY))
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX - topR, y: rect.maxY - botR),
            control: CGPoint(x: rect.maxX - topR, y: rect.maxY)
        )
        path.addLine(to: CGPoint(x: rect.maxX - topR, y: rect.minY + topR))
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX, y: rect.minY),
            control: CGPoint(x: rect.maxX - topR, y: rect.minY)
        )
        return path
    }
}
