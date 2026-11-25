import SwiftUI

/// Outline of the expanded panel — a single solid silhouette, flat top,
/// continuous-curvature bottom corners. On notched displays we deliberately
/// do NOT cut out the camera region: the physical hole hides whatever we
/// draw inside it, and overpainting the small panel wedges at the notch's
/// bottom-outer corners removes the C-shaped seams that a rectangular
/// cutout would otherwise leave against the notch's curved edge.
///
/// `notchWidth` / `notchHeight` are kept on the type for source compat;
/// they no longer affect rendering and can be removed in a follow-up.
struct NotchPanelShape: Shape {
    var notchWidth: CGFloat = 0
    var notchHeight: CGFloat = 0
    var cornerRadius: CGFloat = NotchMetrics.panelCornerRadius
    /// How far the top corners flare out into the screen's top edge
    /// (`NotchShoulders`). Zero beside a hardware notch, whose own corners
    /// do that, and for hit-testing.
    var shoulderRadius: CGFloat = 0

    /// Interpolate `cornerRadius` during `withAnimation` so the bar↔panel
    /// morph stays consistent with its frame size at every step. Without
    /// this the radius snaps to its target on the first frame — when the
    /// shape is still bar-sized (~39pt tall), a 22pt bottom radius briefly
    /// over-rounds the silhouette, leaving a visible seam at the bottom
    /// edge as the spring expands.
    ///
    /// The shoulders ride the same animation: they are wider on the open
    /// panel than on the bar.
    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(cornerRadius, shoulderRadius) }
        set {
            cornerRadius = newValue.first
            shoulderRadius = max(0, newValue.second)
        }
    }

    func path(in rect: CGRect) -> Path {
        var path = UnevenRoundedRectangle(
            cornerRadii: RectangleCornerRadii(
                topLeading: 0,
                bottomLeading: cornerRadius,
                bottomTrailing: cornerRadius,
                topTrailing: 0
            ),
            style: .continuous
        ).path(in: rect)
        if shoulderRadius > 0 {
            path.addPath(NotchShoulders(radius: shoulderRadius).path(in: rect))
        }
        return path
    }
}

/// The two shoulders of an island that hangs from the top of a screen
/// without a notch: outside each top corner, the space between the top
/// edge and a concave quarter circle, so the black runs out into the edge
/// instead of meeting it at a right angle. They lie outside `rect`, one
/// radius to either side.
struct NotchShoulders: Shape {
    var radius: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path()
        guard radius > 0 else { return path }
        // Leading: from the corner out along the top edge, then back down
        // to the side along the arc.
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.minX - radius, y: rect.minY))
        path.addArc(center: CGPoint(x: rect.minX - radius, y: rect.minY + radius), radius: radius,
                    startAngle: .degrees(-90), endAngle: .degrees(0), clockwise: false)
        path.closeSubpath()
        // Trailing, mirrored.
        path.move(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX + radius, y: rect.minY))
        path.addArc(center: CGPoint(x: rect.maxX + radius, y: rect.minY + radius), radius: radius,
                    startAngle: .degrees(-90), endAngle: .degrees(180), clockwise: true)
        path.closeSubpath()
        return path
    }
}

#if PREVIEWS
#Preview("Panel — no notch") {
    NotchPanelShape()
        .fill(Palette.notchBlack)
        .frame(width: 380, height: 320)
        .padding(40)
        .background(Color.gray.opacity(0.2))
}

#Preview("Panel — notched") {
    NotchPanelShape(notchWidth: 200, notchHeight: 32)
        .fill(Palette.notchBlack)
        .frame(width: 420, height: 320)
        .padding(40)
        .background(Color.gray.opacity(0.2))
}
#endif
