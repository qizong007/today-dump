import SwiftUI

/// Continuous Apple-style top-bezel drawer silhouette with concave upper ears flowing out of the display edge.
struct DrawerSilhouetteShape: InsettableShape {
    var topCornerRadius: CGFloat
    var bottomCornerRadius: CGFloat
    var insetAmount: CGFloat = 0
    /// Detached popover posture (opened from the menu bar icon): a plain rounded card, no bezel ears.
    var isDetached: Bool = false

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(topCornerRadius, bottomCornerRadius) }
        set {
            topCornerRadius = newValue.first
            bottomCornerRadius = newValue.second
        }
    }

    func inset(by amount: CGFloat) -> DrawerSilhouetteShape {
        var copy = self
        copy.insetAmount += amount
        return copy
    }

    func path(in rawRect: CGRect) -> Path {
        let rect = rawRect.insetBy(dx: insetAmount, dy: insetAmount)
        if isDetached {
            return Path(roundedRect: rect, cornerRadius: max(0, 16 - insetAmount), style: .continuous)
        }
        let topR = min(topCornerRadius, rect.width * 0.25, rect.height * 0.45)
        let botR = min(bottomCornerRadius, (rect.width - topR * 2) * 0.5, rect.height - topR)

        var path = Path()
        // Top-left outer ear tip
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))

        // Concave top-left ear curving down into the left vertical edge
        path.addQuadCurve(
            to: CGPoint(x: rect.minX + topR, y: rect.minY + topR),
            control: CGPoint(x: rect.minX + topR, y: rect.minY)
        )

        // Left vertical wall
        path.addLine(to: CGPoint(x: rect.minX + topR, y: rect.maxY - botR))

        // Smooth bottom-left corner
        path.addQuadCurve(
            to: CGPoint(x: rect.minX + topR + botR, y: rect.maxY),
            control: CGPoint(x: rect.minX + topR, y: rect.maxY)
        )

        // Bottom edge
        path.addLine(to: CGPoint(x: rect.maxX - topR - botR, y: rect.maxY))

        // Smooth bottom-right corner
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX - topR, y: rect.maxY - botR),
            control: CGPoint(x: rect.maxX - topR, y: rect.maxY)
        )

        // Right vertical wall
        path.addLine(to: CGPoint(x: rect.maxX - topR, y: rect.minY + topR))

        // Concave top-right ear curving back out to the top bezel
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX, y: rect.minY),
            control: CGPoint(x: rect.maxX - topR, y: rect.minY)
        )

        path.closeSubpath()
        return path
    }
}
