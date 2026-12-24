import SwiftUI

/// Custom SwiftUI `Shape` for the Taskaty Dynamic Island housing.
///
/// When attached to the top bezel (`earRadius > 0`), draws smooth concave outward
/// top-left and top-right ear fillets (matching the hardware notch blend style)
/// flowing cleanly down into continuous rounded bottom corners.
/// When floating on a non-notch / external display (`earRadius == 0`), renders a
/// sleek rounded pill container on all four corners.
public struct NotchEarShape: Shape {
    public var earRadius: CGFloat
    public var bottomRadius: CGFloat

    public init(earRadius: CGFloat = 14, bottomRadius: CGFloat = 26) {
        self.earRadius = earRadius
        self.bottomRadius = bottomRadius
    }

    public var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(earRadius, bottomRadius) }
        set {
            earRadius = newValue.first
            bottomRadius = newValue.second
        }
    }

    public func path(in rect: CGRect) -> Path {
        let minX = rect.minX
        let maxX = rect.maxX
        let minY = rect.minY
        let maxY = rect.maxY

        let er = max(0, min(earRadius, min(rect.width * 0.25, rect.height * 0.5)))

        // Non-notch floating pill fallback (no bezel ears).
        if er < 0.5 {
            let br = max(0, min(bottomRadius, min(rect.width * 0.5, rect.height * 0.5)))
            return RoundedRectangle(cornerRadius: br, style: .continuous).path(in: rect)
        }

        let innerWidth = max(0, rect.width - 2 * er)
        let br = max(0, min(bottomRadius, min(innerWidth * 0.5, max(0, rect.height - er))))

        var path = Path()

        // Start at top-left outer ear tip touching the screen bezel.
        path.move(to: CGPoint(x: minX, y: minY))

        // Top-left concave outward ear fillet curving down into the left vertical wall.
        // In SwiftUI Y-down coordinates, center (minX, minY + er), -90° -> 0° clockwise: false
        // arcs smoothly downward and inward, kissing the top bezel tangentially.
        path.addArc(
            center: CGPoint(x: minX, y: minY + er),
            radius: er,
            startAngle: .degrees(-90),
            endAngle: .degrees(0),
            clockwise: false
        )

        // Left vertical side.
        path.addLine(to: CGPoint(x: minX + er, y: maxY - br))

        // Bottom-left convex rounded corner (180° -> 90°, clockwise: true in Y-down).
        if br > 0 {
            path.addArc(
                center: CGPoint(x: minX + er + br, y: maxY - br),
                radius: br,
                startAngle: .degrees(180),
                endAngle: .degrees(90),
                clockwise: true
            )
        }

        // Bottom horizontal edge.
        path.addLine(to: CGPoint(x: maxX - er - br, y: maxY))

        // Bottom-right convex rounded corner (90° -> 0°, clockwise: true in Y-down).
        if br > 0 {
            path.addArc(
                center: CGPoint(x: maxX - er - br, y: maxY - br),
                radius: br,
                startAngle: .degrees(90),
                endAngle: .degrees(0),
                clockwise: true
            )
        }

        // Right vertical side.
        path.addLine(to: CGPoint(x: maxX - er, y: minY + er))

        // Top-right concave outward ear fillet curving back up to the screen bezel.
        path.addArc(
            center: CGPoint(x: maxX, y: minY + er),
            radius: er,
            startAngle: .degrees(180),
            endAngle: .degrees(270),
            clockwise: false
        )

        // Top edge back to start.
        path.closeSubpath()
        return path
    }
}
