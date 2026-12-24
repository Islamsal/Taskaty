import SwiftUI
import TaskatyCore

// MARK: - Top-Center Clockwise Rounded Rectangle Path

/// A continuous rounded-rectangle path that ALWAYS starts at exact 12 o'clock (top center)
/// and sweeps smoothly clockwise around the full perimeter, ensuring deterministic `trim(from:to:)`
/// day-progress tracking without corner seams or platform path-origin drift.
public struct TopCenterRoundedRectPath: Shape {
    public var cornerRadius: CGFloat

    public init(cornerRadius: CGFloat) {
        self.cornerRadius = cornerRadius
    }

    public var animatableData: CGFloat {
        get { cornerRadius }
        set { cornerRadius = newValue }
    }

    public func path(in rect: CGRect) -> Path {
        let r = Self.clampedRadius(cornerRadius, in: rect)
        let midX = rect.midX
        let minX = rect.minX
        let maxX = rect.maxX
        let minY = rect.minY
        let maxY = rect.maxY

        var path = Path()
        // Start at 12 o'clock (top center)
        path.move(to: CGPoint(x: midX, y: minY))
        // Top-right straight segment
        path.addLine(to: CGPoint(x: maxX - r, y: minY))
        // Top-right corner arc (-90° -> 0°, clockwise on screen coords = false in SwiftUI Y-down)
        path.addArc(
            center: CGPoint(x: maxX - r, y: minY + r),
            radius: r,
            startAngle: .degrees(-90),
            endAngle: .degrees(0),
            clockwise: false
        )
        // Right straight segment
        path.addLine(to: CGPoint(x: maxX, y: maxY - r))
        // Bottom-right corner arc (0° -> 90°)
        path.addArc(
            center: CGPoint(x: maxX - r, y: maxY - r),
            radius: r,
            startAngle: .degrees(0),
            endAngle: .degrees(90),
            clockwise: false
        )
        // Bottom straight segment
        path.addLine(to: CGPoint(x: minX + r, y: maxY))
        // Bottom-left corner arc (90° -> 180°)
        path.addArc(
            center: CGPoint(x: minX + r, y: maxY - r),
            radius: r,
            startAngle: .degrees(90),
            endAngle: .degrees(180),
            clockwise: false
        )
        // Left straight segment
        path.addLine(to: CGPoint(x: minX, y: minY + r))
        // Top-left corner arc (180° -> 270°)
        path.addArc(
            center: CGPoint(x: minX + r, y: minY + r),
            radius: r,
            startAngle: .degrees(180),
            endAngle: .degrees(270),
            clockwise: false
        )
        // Top-left straight segment back to 12 o'clock
        path.addLine(to: CGPoint(x: midX, y: minY))
        return path
    }

    /// Computes the exact point along the perimeter at `fraction` (`0...1`) by arc length,
    /// matching SwiftUI's `trim(from: 0, to: fraction)` for placing the specular leading tip.
    public static func point(at fraction: Double, in rect: CGRect, cornerRadius: CGFloat) -> CGPoint {
        let clamped = min(max(fraction, 0.0), 1.0)
        let r = clampedRadius(cornerRadius, in: rect)
        let halfTop = max(0, (rect.width * 0.5) - r)
        let horiz = max(0, rect.width - 2 * r)
        let vert = max(0, rect.height - 2 * r)
        let quarterArc = CGFloat.pi * 0.5 * r
        let total = 2 * horiz + 2 * vert + 4 * quarterArc

        guard total > 0 else { return CGPoint(x: rect.midX, y: rect.minY) }
        var dist = CGFloat(clamped) * total

        // 1. Top-right half segment
        if dist <= halfTop {
            return CGPoint(x: rect.midX + dist, y: rect.minY)
        }
        dist -= halfTop

        // 2. Top-right corner arc (-90° -> 0°)
        if dist <= quarterArc, r > 0 {
            let angle = -CGFloat.pi * 0.5 + (dist / r)
            return CGPoint(
                x: (rect.maxX - r) + cos(angle) * r,
                y: (rect.minY + r) + sin(angle) * r
            )
        }
        dist -= quarterArc

        // 3. Right edge
        if dist <= vert {
            return CGPoint(x: rect.maxX, y: rect.minY + r + dist)
        }
        dist -= vert

        // 4. Bottom-right corner arc (0° -> 90°)
        if dist <= quarterArc, r > 0 {
            let angle = dist / r
            return CGPoint(
                x: (rect.maxX - r) + cos(angle) * r,
                y: (rect.maxY - r) + sin(angle) * r
            )
        }
        dist -= quarterArc

        // 5. Bottom edge
        if dist <= horiz {
            return CGPoint(x: rect.maxX - r - dist, y: rect.maxY)
        }
        dist -= horiz

        // 6. Bottom-left corner arc (90° -> 180°)
        if dist <= quarterArc, r > 0 {
            let angle = CGFloat.pi * 0.5 + (dist / r)
            return CGPoint(
                x: (rect.minX + r) + cos(angle) * r,
                y: (rect.maxY - r) + sin(angle) * r
            )
        }
        dist -= quarterArc

        // 7. Left edge
        if dist <= vert {
            return CGPoint(x: rect.minX, y: rect.maxY - r - dist)
        }
        dist -= vert

        // 8. Top-left corner arc (180° -> 270°)
        if dist <= quarterArc, r > 0 {
            let angle = CGFloat.pi + (dist / r)
            return CGPoint(
                x: (rect.minX + r) + cos(angle) * r,
                y: (rect.minY + r) + sin(angle) * r
            )
        }
        dist -= quarterArc

        // 9. Top-left half segment back to 12 o'clock
        return CGPoint(x: rect.minX + r + min(dist, halfTop), y: rect.minY)
    }

    private static func clampedRadius(_ radius: CGFloat, in rect: CGRect) -> CGFloat {
        max(0, min(radius, min(rect.width, rect.height) * 0.5))
    }
}

// MARK: - Perimeter Progress Ring Overlay

/// Surrounding continuous rounded-rectangle perimeter timer ring (inspired by the `20 Seconds`
/// perimeter capsule reference). Visualizes elapsed day progress cleanly without cluttered text.
public struct PerimeterProgressRingOverlay: View {
    @Environment(\.taskatyPalette) private var envPalette

    public let progress: Double
    public let cornerRadius: CGFloat
    public let lineWidth: CGFloat
    public let inset: CGFloat
    public let showsLeadingTip: Bool
    public let showsGlow: Bool
    public let forceDarkRing: Bool
    private let overridePalette: TaskatyPalette?

    public init(
        progress: Double,
        cornerRadius: CGFloat = TaskatyMetrics.radiusCard,
        lineWidth: CGFloat = 3.25,
        inset: CGFloat = 0,
        showsLeadingTip: Bool = true,
        showsGlow: Bool = true,
        forceDarkRing: Bool = false,
        palette: TaskatyPalette? = nil
    ) {
        self.progress = progress
        self.cornerRadius = cornerRadius
        self.lineWidth = lineWidth
        self.inset = inset
        self.showsLeadingTip = showsLeadingTip
        self.showsGlow = showsGlow
        self.forceDarkRing = forceDarkRing
        self.overridePalette = palette
    }

    private var activePalette: TaskatyPalette {
        let base = overridePalette ?? envPalette
        if forceDarkRing {
            return TaskatyPalette(theme: .dark, accent: base.accentLight)
        }
        return base
    }

    public var body: some View {
        let palette = activePalette
        let clamped = min(max(progress, 0.0), 1.0)
        let effectiveInset = inset + lineWidth * 0.5
        let effectiveRadius = max(2, cornerRadius - effectiveInset)
        let ringShape = TopCenterRoundedRectPath(cornerRadius: effectiveRadius)
        let strokeStyle = StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round)

        GeometryReader { proxy in
            let rect = CGRect(origin: .zero, size: proxy.size).insetBy(dx: effectiveInset, dy: effectiveInset)

            ZStack {
                // 1. Recessed muted full-perimeter track (100% loop)
                ringShape
                    .stroke(palette.ringTrack, style: strokeStyle)
                    .padding(effectiveInset)

                // 2. Subtle physical luminous bloom hugging the active progress arc (dark surfaces)
                if showsGlow && palette.isDark && clamped > 0.002 {
                    ringShape
                        .trim(from: 0, to: clamped)
                        .stroke(
                            palette.ringBloom.opacity(0.32),
                            style: StrokeStyle(lineWidth: lineWidth + 3.0, lineCap: .round, lineJoin: .round)
                        )
                        .padding(effectiveInset)
                        .blur(radius: 4.5)
                }

                // 3. Crisp active progress arc sweeping clockwise from 12 o'clock
                if clamped > 0.001 {
                    ringShape
                        .trim(from: 0, to: clamped)
                        .stroke(
                            palette.ringActive,
                            style: strokeStyle
                        )
                        .padding(effectiveInset)
                }

                // 4. Delicate specular bright catchlight at the exact leading edge (dark luminous mode)
                if showsLeadingTip && palette.isDark && clamped > 0.006 && clamped < 0.996 {
                    let tip = TopCenterRoundedRectPath.point(
                        at: clamped,
                        in: rect,
                        cornerRadius: effectiveRadius
                    )

                    Circle()
                        .fill(palette.ringTip)
                        .frame(width: lineWidth + 1.4, height: lineWidth + 1.4)
                        .shadow(
                            color: palette.ringTip.opacity(0.92),
                            radius: 3.5
                        )
                        .position(tip)
                }
            }
        }
        .allowsHitTesting(false)
        .animation(.easeInOut(duration: 0.45), value: clamped)
    }
}

// MARK: - Container Wrapper & Modifier

/// Wraps any SwiftUI card or panel inside a recessed outer frame with a continuous
/// perimeter day-progress ring around its border.
public struct PerimeterProgressRing<Content: View>: View {
    public let progress: Double
    public let cornerRadius: CGFloat
    public let lineWidth: CGFloat
    public let ringPadding: CGFloat
    public let showsLeadingTip: Bool
    public let showsGlow: Bool
    public let forceDarkRing: Bool
    private let palette: TaskatyPalette?
    private let content: Content

    public init(
        progress: Double,
        cornerRadius: CGFloat = TaskatyMetrics.radiusCard,
        lineWidth: CGFloat = 3.25,
        ringPadding: CGFloat = 5,
        showsLeadingTip: Bool = true,
        showsGlow: Bool = true,
        forceDarkRing: Bool = false,
        palette: TaskatyPalette? = nil,
        @ViewBuilder content: () -> Content
    ) {
        self.progress = progress
        self.cornerRadius = cornerRadius
        self.lineWidth = lineWidth
        self.ringPadding = ringPadding
        self.showsLeadingTip = showsLeadingTip
        self.showsGlow = showsGlow
        self.forceDarkRing = forceDarkRing
        self.palette = palette
        self.content = content()
    }

    public var body: some View {
        content
            .padding(ringPadding + lineWidth)
            .overlay {
                PerimeterProgressRingOverlay(
                    progress: progress,
                    cornerRadius: cornerRadius,
                    lineWidth: lineWidth,
                    inset: ringPadding * 0.45,
                    showsLeadingTip: showsLeadingTip,
                    showsGlow: showsGlow,
                    forceDarkRing: forceDarkRing,
                    palette: palette
                )
            }
    }
}

public extension View {
    /// Overlays a continuous 12-o'clock clockwise day-progress perimeter ring onto any view.
    func perimeterProgressRing(
        progress: Double,
        cornerRadius: CGFloat = TaskatyMetrics.radiusCard,
        lineWidth: CGFloat = 3.25,
        inset: CGFloat = 2,
        showsLeadingTip: Bool = true,
        showsGlow: Bool = true,
        forceDarkRing: Bool = false,
        palette: TaskatyPalette? = nil
    ) -> some View {
        overlay {
            PerimeterProgressRingOverlay(
                progress: progress,
                cornerRadius: cornerRadius,
                lineWidth: lineWidth,
                inset: inset,
                showsLeadingTip: showsLeadingTip,
                showsGlow: showsGlow,
                forceDarkRing: forceDarkRing,
                palette: palette
            )
        }
    }
}
