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

    /// Exact total arc length of the perimeter for pixel-accurate trim offsets.
    public static func perimeterLength(in rect: CGRect, cornerRadius: CGFloat) -> CGFloat {
        let r = clampedRadius(cornerRadius, in: rect)
        let horiz = max(0, rect.width - 2 * r)
        let vert = max(0, rect.height - 2 * r)
        let quarterArc = CGFloat.pi * 0.5 * r
        return 2 * horiz + 2 * vert + 4 * quarterArc
    }

    /// Computes the exact point along the perimeter at `fraction` (`0...1`) by arc length,
    /// matching SwiftUI's `trim(from: 0, to: fraction)` for placing the crisp leading tip.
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

    /// Exact signed distance from `point` to a rounded-rectangle centerline (`rect`, `cornerRadius`).
    /// Returns `0` directly on the stroke centerline, negative inside, positive outside.
    public static func signedDistance(from point: CGPoint, to rect: CGRect, cornerRadius: CGFloat) -> CGFloat {
        guard rect.width > 0, rect.height > 0 else { return .greatestFiniteMagnitude }
        let r = clampedRadius(cornerRadius, in: rect)
        let halfW = rect.width * 0.5
        let halfH = rect.height * 0.5
        let centerX = rect.midX
        let centerY = rect.midY
        let qx = abs(point.x - centerX) - (halfW - r)
        let qy = abs(point.y - centerY) - (halfH - r)
        let outsideX = max(qx, 0)
        let outsideY = max(qy, 0)
        let outsideLen = hypot(outsideX, outsideY)
        let insideDist = min(max(qx, qy), 0)
        return outsideLen + insideDist - r
    }

    /// Returns `true` strictly when `point` lies within `bandHalfWidth` points of the
    /// perimeter ring stroke centerline (never inside the card body and never outside the halo).
    public static func isPointOnPerimeterRing(
        _ point: CGPoint,
        in rect: CGRect,
        cornerRadius: CGFloat,
        inset: CGFloat = 0,
        lineWidth: CGFloat = 2.75,
        bandHalfWidth: CGFloat = 11.0
    ) -> Bool {
        let effectiveInset = inset + lineWidth * 0.5
        let effectiveRadius = max(2, cornerRadius - effectiveInset)
        let ringRect = rect.insetBy(dx: effectiveInset, dy: effectiveInset)
        guard ringRect.width > 0, ringRect.height > 0 else { return false }
        let sd = signedDistance(from: point, to: ringRect, cornerRadius: effectiveRadius)
        return abs(sd) <= bandHalfWidth
    }

    private static func clampedRadius(_ radius: CGFloat, in rect: CGRect) -> CGFloat {
        max(0, min(radius, min(rect.width, rect.height) * 0.5))
    }
}

// MARK: - Exterior-Only Glow Mask Shape

/// Even-odd exterior cutout shape: fills the entire expanded glow canvas EXCEPT the interior
/// of the rounded-rectangle card, enforcing 100% strictly outward-only glow with zero inward bleed.
private struct ExteriorOnlyRingMaskShape: Shape {
    let innerInset: CGFloat
    let innerCornerRadius: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.addRect(rect)
        let innerRect = rect.insetBy(dx: innerInset, dy: innerInset)
        if innerRect.width > 0, innerRect.height > 0 {
            path.addPath(TopCenterRoundedRectPath(cornerRadius: innerCornerRadius).path(in: innerRect))
        }
        return path
    }
}

// MARK: - Perimeter Progress Ring Overlay

/// Surrounding continuous rounded-rectangle perimeter timer ring (inspired by the `20 Seconds`
/// perimeter capsule reference).
///
/// Lighting physics:
/// - Expanded `32pt` transparent bleed canvas prevents Gaussian blur clipping (zero squared corners).
/// - Even-odd exterior mask restricts glow 100% strictly OUTWARD from ONLY the elapsed white/ice-blue
///   arc (zero inward bleed, zero glow on the unlit remaining-time track).
/// - Leading head circle is strictly excluded from all glow layers and renders cleanly on its own
///   unfiltered top layer with zero halo or shadow.
/// - Always 100% non-hit-testing (`.allowsHitTesting(false)`). Interactive hover & click belong
///   to AppKit's `.activeAlways` tracking layer via `TopCenterRoundedRectPath.isPointOnPerimeterRing`
///   so `.nonactivatingPanel` windows receive accurate hover and never steal interior card clicks.
public struct PerimeterProgressRingOverlay: View {
    @Environment(\.taskatyPalette) private var envPalette

    public let progress: Double
    public let cornerRadius: CGFloat
    public let lineWidth: CGFloat
    public let inset: CGFloat
    public let showsLeadingTip: Bool
    public let showsGlow: Bool
    public let forceDarkRing: Bool
    public let isHoverHighlighted: Bool
    public let celebrationToken: Int
    public let onRingHover: ((Bool) -> Void)?
    public let onRingTap: (() -> Void)?
    private let overridePalette: TaskatyPalette?

    @ViewState private var isCelebrating: Bool = false
    @ViewState private var rippleProgress: CGFloat = 0.0
    @ViewState private var rippleOpacity: Double = 0.0
    @ViewState private var rippleGeneration: Int = 0

    private static let glowBleed: CGFloat = 32
    private static let rippleBleed: CGFloat = 44

    public init(
        progress: Double,
        cornerRadius: CGFloat = TaskatyMetrics.radiusCard,
        lineWidth: CGFloat = 3.25,
        inset: CGFloat = 0,
        showsLeadingTip: Bool = true,
        showsGlow: Bool = true,
        forceDarkRing: Bool = false,
        isHoverHighlighted: Bool = false,
        celebrationToken: Int = 0,
        onRingHover: ((Bool) -> Void)? = nil,
        onRingTap: (() -> Void)? = nil,
        palette: TaskatyPalette? = nil
    ) {
        self.progress = progress
        self.cornerRadius = cornerRadius
        self.lineWidth = lineWidth
        self.inset = inset
        self.showsLeadingTip = showsLeadingTip
        self.showsGlow = showsGlow
        self.forceDarkRing = forceDarkRing
        self.isHoverHighlighted = isHoverHighlighted
        self.celebrationToken = celebrationToken
        self.onRingHover = onRingHover
        self.onRingTap = onRingTap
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
        let bleed = Self.glowBleed

        GeometryReader { proxy in
            let rect = CGRect(origin: .zero, size: proxy.size).insetBy(dx: effectiveInset, dy: effectiveInset)
            let perimeter = max(1, TopCenterRoundedRectPath.perimeterLength(in: rect, cornerRadius: effectiveRadius))
            let showTip = showsLeadingTip && palette.isDark && clamped > 0.006 && clamped < 0.996
            let tipDiameter = lineWidth + 1.6
            let tipPoint = TopCenterRoundedRectPath.point(at: clamped, in: rect, cornerRadius: effectiveRadius)

            // Trim the glow stroke slightly short of the leading head circle so the circle itself has ZERO glow halo.
            let headExclusionPx: CGFloat = showTip ? (tipDiameter * 0.5 + 5.0) : 0
            let glowEndFraction = max(0.0, clamped - Double(headExclusionPx / perimeter))

            let outerOpacity: Double = {
                if palette.isDark {
                    return isHoverHighlighted ? 0.46 : 0.08
                } else {
                    return isHoverHighlighted ? 0.24 : 0.0
                }
            }()

            let rimOpacity: Double = {
                if palette.isDark {
                    return isHoverHighlighted ? 0.62 : 0.12
                } else {
                    return isHoverHighlighted ? 0.34 : 0.0
                }
            }()

            ZStack {
                // 1. Outward-only rounded atmospheric glow on an expanded bleed canvas (ZERO squared corners!)
                if showsGlow && glowEndFraction > 0.002 && (outerOpacity > 0 || rimOpacity > 0) {
                    ZStack {
                        // Soft wide outward halo
                        ringShape
                            .trim(from: 0, to: glowEndFraction)
                            .stroke(
                                palette.ringBloom.opacity(outerOpacity),
                                style: StrokeStyle(
                                    lineWidth: lineWidth + (isHoverHighlighted ? 5.6 : 3.0),
                                    lineCap: .butt,
                                    lineJoin: .round
                                )
                            )
                            .padding(bleed + effectiveInset)
                            .blur(radius: isHoverHighlighted ? 7.0 : 4.5)

                        // Tight crisp outer rim sheen
                        ringShape
                            .trim(from: 0, to: glowEndFraction)
                            .stroke(
                                palette.ringBloom.opacity(rimOpacity),
                                style: StrokeStyle(
                                    lineWidth: lineWidth + (isHoverHighlighted ? 2.4 : 1.2),
                                    lineCap: .butt,
                                    lineJoin: .round
                                )
                            )
                            .padding(bleed + effectiveInset)
                            .blur(radius: isHoverHighlighted ? 2.6 : 1.6)
                    }
                    .frame(
                        width: proxy.size.width + bleed * 2,
                        height: proxy.size.height + bleed * 2
                    )
                    .mask {
                        // Exterior-only mask + smooth feathered radial exclusion over the leading head circle
                        ZStack {
                            ExteriorOnlyRingMaskShape(
                                innerInset: bleed + effectiveInset,
                                innerCornerRadius: effectiveRadius
                            )
                            .fill(Color.white, style: FillStyle(eoFill: true))

                            if showTip {
                                Circle()
                                    .fill(
                                        RadialGradient(
                                            stops: [
                                                .init(color: .black, location: 0.0),
                                                .init(color: .black, location: 0.56),
                                                .init(color: .clear, location: 1.0)
                                            ],
                                            center: .center,
                                            startRadius: 0,
                                            endRadius: tipDiameter * 0.5 + 11.0
                                        )
                                    )
                                    .frame(
                                        width: (tipDiameter * 0.5 + 11.0) * 2,
                                        height: (tipDiameter * 0.5 + 11.0) * 2
                                    )
                                    .position(x: tipPoint.x + bleed, y: tipPoint.y + bleed)
                                    .blendMode(.destinationOut)
                            }
                        }
                        .compositingGroup()
                    }
                    .position(x: proxy.size.width * 0.5, y: proxy.size.height * 0.5)
                    .allowsHitTesting(false)
                }

                // 2. Recessed muted full-perimeter track (100% loop, zero glow)
                ringShape
                    .stroke(palette.ringTrack, style: strokeStyle)
                    .padding(effectiveInset)
                    .allowsHitTesting(false)

                // 3. Crisp active progress arc sweeping clockwise from 12 o'clock
                if clamped > 0.001 {
                    ringShape
                        .trim(from: 0, to: clamped)
                        .stroke(
                            palette.ringActive,
                            style: strokeStyle
                        )
                        .padding(effectiveInset)
                        .allowsHitTesting(false)
                }

                // 4. Razor-crisp leading head circle on its own unfiltered top layer (ZERO glow/shadow!)
                if showTip {
                    Circle()
                        .fill(palette.ringTip)
                        .frame(width: tipDiameter, height: tipDiameter)
                        .position(tipPoint)
                        .allowsHitTesting(false)
                }

                // 5. Organic All-Clear sculptural outward halo ripple (zero GPU cost when idle)
                if isCelebrating {
                    let rippleBleed = Self.rippleBleed
                    let maxDim = max(proxy.size.width, proxy.size.height, 1.0)
                    let targetScale = 1.0 + min(14.0 / maxDim, 0.032)
                    let currentScale = 1.0 + (targetScale - 1.0) * rippleProgress

                    ZStack {
                        ringShape
                            .stroke(
                                palette.lightBloom,
                                style: StrokeStyle(
                                    lineWidth: lineWidth + 3.5,
                                    lineCap: .round,
                                    lineJoin: .round
                                )
                            )
                            .padding(rippleBleed + effectiveInset)
                            .blur(radius: 5.5)

                        ringShape
                            .stroke(
                                palette.lightBloom,
                                style: StrokeStyle(
                                    lineWidth: lineWidth,
                                    lineCap: .round,
                                    lineJoin: .round
                                )
                            )
                            .padding(rippleBleed + effectiveInset)
                            .blur(radius: 1.0)
                    }
                    .scaleEffect(currentScale)
                    .frame(
                        width: proxy.size.width + rippleBleed * 2,
                        height: proxy.size.height + rippleBleed * 2
                    )
                    .mask {
                        ExteriorOnlyRingMaskShape(
                            innerInset: rippleBleed + effectiveInset,
                            innerCornerRadius: effectiveRadius
                        )
                        .fill(Color.white, style: FillStyle(eoFill: true))
                    }
                    .opacity(rippleOpacity)
                    .position(x: proxy.size.width * 0.5, y: proxy.size.height * 0.5)
                    .allowsHitTesting(false)
                    .id(rippleGeneration)
                }
            }
        }
        .allowsHitTesting(false)
        .animation(.easeInOut(duration: 0.45), value: clamped)
        .animation(.easeOut(duration: 0.22), value: isHoverHighlighted)
        .onChange(of: celebrationToken) { oldValue, newValue in
            guard newValue > oldValue, newValue > 0 else { return }
            triggerCelebrationRipple()
        }
    }

    private func triggerCelebrationRipple() {
        rippleGeneration += 1
        let activeGeneration = rippleGeneration

        var resetTransaction = Transaction()
        resetTransaction.disablesAnimations = true
        withTransaction(resetTransaction) {
            isCelebrating = true
            rippleProgress = 0.0
            rippleOpacity = 0.65
        }

        DispatchQueue.main.async {
            guard rippleGeneration == activeGeneration else { return }
            withAnimation(.easeOut(duration: 1.15)) {
                rippleProgress = 1.0
                rippleOpacity = 0.0
            }
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 1.22) {
            guard rippleGeneration == activeGeneration else { return }
            isCelebrating = false
            rippleProgress = 0.0
            rippleOpacity = 0.0
        }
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
    public let isHoverHighlighted: Bool
    public let celebrationToken: Int
    public let onRingHover: ((Bool) -> Void)?
    public let onRingTap: (() -> Void)?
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
        isHoverHighlighted: Bool = false,
        celebrationToken: Int = 0,
        onRingHover: ((Bool) -> Void)? = nil,
        onRingTap: (() -> Void)? = nil,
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
        self.isHoverHighlighted = isHoverHighlighted
        self.celebrationToken = celebrationToken
        self.onRingHover = onRingHover
        self.onRingTap = onRingTap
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
                    isHoverHighlighted: isHoverHighlighted,
                    celebrationToken: celebrationToken,
                    onRingHover: onRingHover,
                    onRingTap: onRingTap,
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
        isHoverHighlighted: Bool = false,
        celebrationToken: Int = 0,
        onRingHover: ((Bool) -> Void)? = nil,
        onRingTap: (() -> Void)? = nil,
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
                isHoverHighlighted: isHoverHighlighted,
                celebrationToken: celebrationToken,
                onRingHover: onRingHover,
                onRingTap: onRingTap,
                palette: palette
            )
        }
    }
}
