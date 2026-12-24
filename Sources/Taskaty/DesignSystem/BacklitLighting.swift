import SwiftUI
import TaskatyCore

// MARK: - Smoked Glass Surface

/// Dark smoked-glass container with directional specular top-and-bottom rim catchlight
/// fading softly along vertical edges (faithful to the backlit hardware-icon lighting reference).
public struct SmokedGlassSurface: ViewModifier {
    @Environment(\.taskatyPalette) private var envPalette

    private let cornerRadius: CGFloat
    private let elevated: Bool
    private let forceDarkSurface: Bool
    private let overridePalette: TaskatyPalette?

    public init(
        cornerRadius: CGFloat = TaskatyMetrics.radiusCard,
        elevated: Bool = false,
        forceDarkSurface: Bool = false,
        palette: TaskatyPalette? = nil
    ) {
        self.cornerRadius = cornerRadius
        self.elevated = elevated
        self.forceDarkSurface = forceDarkSurface
        self.overridePalette = palette
    }

    private var activePalette: TaskatyPalette {
        if forceDarkSurface {
            let base = overridePalette ?? envPalette
            return TaskatyPalette(theme: .dark, accent: base.accentLight)
        }
        return overridePalette ?? envPalette
    }

    public func body(content: Content) -> some View {
        let palette = activePalette
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

        content
            .background {
                shape
                    .fill(
                        LinearGradient(
                            colors: elevated
                                ? [palette.smokedGlassElevatedTop, palette.smokedGlassElevatedBottom]
                                : [palette.smokedGlassTop, palette.smokedGlassBottom],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
            }
            .overlay {
                // Machined specular top & bottom rim catchlight fading to ~3% along vertical sides.
                shape
                    .strokeBorder(
                        LinearGradient(
                            stops: [
                                .init(color: palette.specularTop, location: 0.00),
                                .init(color: palette.specularSide.opacity(2.0), location: 0.16),
                                .init(color: palette.specularSide, location: 0.44),
                                .init(color: palette.specularSide, location: 0.56),
                                .init(color: palette.specularSide.opacity(1.6), location: 0.84),
                                .init(color: palette.specularBottom, location: 1.00)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 1
                    )
                    .allowsHitTesting(false)
            }
            .clipShape(shape)
    }
}

public extension View {
    func smokedGlassSurface(
        cornerRadius: CGFloat = TaskatyMetrics.radiusCard,
        elevated: Bool = false,
        forceDarkSurface: Bool = false,
        palette: TaskatyPalette? = nil
    ) -> some View {
        modifier(
            SmokedGlassSurface(
                cornerRadius: cornerRadius,
                elevated: elevated,
                forceDarkSurface: forceDarkSurface,
                palette: palette
            )
        )
    }
}

// MARK: - Custom-Glyph Backlit Icon Badge

/// Generic squircle icon badge sharing the exact calm matte obsidian/ivory interior,
/// luminous perimeter rim catchlight, and outward-fading white/ice-blue edge halo
/// of `BacklitIconBadge`, parameterized by any custom vector glyph view.
public struct CustomBacklitIconBadge<Glyph: View>: View {
    @Environment(\.taskatyPalette) private var envPalette

    public let size: CGFloat
    public let isActive: Bool
    public let emitterAlignment: UnitPoint
    public let forceDarkGlass: Bool
    private let overridePalette: TaskatyPalette?
    private let glyph: Glyph

    public init(
        size: CGFloat = 28,
        isActive: Bool = true,
        emitterAlignment: UnitPoint = UnitPoint(x: 0.5, y: 0.28),
        forceDarkGlass: Bool = false,
        palette: TaskatyPalette? = nil,
        @ViewBuilder glyph: () -> Glyph
    ) {
        self.size = size
        self.isActive = isActive
        self.emitterAlignment = emitterAlignment
        self.forceDarkGlass = forceDarkGlass
        self.overridePalette = palette
        self.glyph = glyph()
    }

    private var palette: TaskatyPalette {
        let base = overridePalette ?? envPalette
        if forceDarkGlass {
            return TaskatyPalette(theme: .dark, accent: base.accentLight)
        }
        return base
    }

    public var body: some View {
        let cornerRadius = size * 0.27
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let glyphColor: Color = palette.isDark
            ? (isActive ? palette.textPrimary : palette.textSecondary.opacity(0.84))
            : (isActive ? palette.lightCore : palette.textSecondary)

        ZStack {
            // 1. Calm matte container tile (central area stays clean dark obsidian / warm ivory)
            shape
                .fill(
                    LinearGradient(
                        colors: palette.isDark
                            ? (isActive
                                ? [Color(hex: 0x17171C), Color(hex: 0x131317)]
                                : [Color(hex: 0x121216), Color(hex: 0x15151A)])
                            : (isActive
                                ? [Color(hex: 0xFDFBF7), Color(hex: 0xF3EFE6)]
                                : [Color(hex: 0xF5F1E9), Color(hex: 0xECE6DB)]),
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )

            // 2. Whisper-faint edge-only top perimeter sheen (zero center orb)
            if isActive && palette.isDark {
                shape
                    .fill(
                        LinearGradient(
                            stops: [
                                .init(color: palette.lightBloom.opacity(0.10), location: 0.0),
                                .init(color: palette.lightBloom.opacity(0.03), location: 0.22),
                                .init(color: .clear, location: 0.48)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
            }

            // 3. Razor-crisp, unobstructed custom vector glyph
            glyph
                .foregroundStyle(glyphColor)

            // 4. Delicate luminous perimeter rim catchlight
            shape
                .strokeBorder(
                    LinearGradient(
                        stops: [
                            .init(
                                color: palette.isDark
                                    ? (isActive ? palette.lightCore.opacity(0.42) : Color.white.opacity(0.14))
                                    : (isActive ? palette.lightCore.opacity(0.24) : Color.white.opacity(0.85)),
                                location: 0.0
                            ),
                            .init(
                                color: palette.isDark
                                    ? (isActive ? palette.lightBloom.opacity(0.15) : palette.specularSide)
                                    : (isActive ? palette.lightCore.opacity(0.10) : Color.black.opacity(0.04)),
                                location: 0.44
                            ),
                            .init(
                                color: palette.isDark
                                    ? (isActive ? palette.lightBloom.opacity(0.13) : palette.specularSide)
                                    : (isActive ? palette.lightCore.opacity(0.08) : Color.black.opacity(0.04)),
                                location: 0.56
                            ),
                            .init(
                                color: palette.isDark
                                    ? (isActive ? palette.lightCore.opacity(0.24) : Color.white.opacity(0.08))
                                    : (isActive ? palette.lightCore.opacity(0.16) : Color.black.opacity(0.10)),
                                location: 1.0
                            )
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: isActive ? 0.95 : 0.85
                )
        }
        .frame(width: size, height: size)
        // 5. Seamless outward-fading ambient edge halo (zero clipped outer box)
        .shadow(
            color: isActive
                ? (palette.isDark ? palette.lightBloom.opacity(0.26) : palette.lightBloom.opacity(0.12))
                : .clear,
            radius: palette.isDark ? size * 0.24 : size * 0.14,
            x: 0,
            y: 0
        )
        .background {
            if isActive && palette.isDark {
                Circle()
                    .fill(
                        RadialGradient(
                            stops: [
                                .init(color: palette.lightBloom.opacity(0.20), location: 0.28),
                                .init(color: palette.lightBloom.opacity(0.08), location: 0.56),
                                .init(color: palette.lightBloom.opacity(0.02), location: 0.80),
                                .init(color: .clear, location: 1.0)
                            ],
                            center: .center,
                            startRadius: size * 0.16,
                            endRadius: size * 0.82
                        )
                    )
                    .frame(width: size * 1.68, height: size * 1.68)
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }
        }
        .animation(TaskatyMetrics.easeHover, value: isActive)
    }
}

// MARK: - Backlit Icon Badge

/// Squircle icon badge with a calm matte obsidian/ivory interior for 100% crisp glyph legibility
/// and a delicate outward-fading white (or ice-blue) ambient halo + perimeter rim catchlight
/// blooming softly from the tile's edges outward — never obscuring the icon strokes.
public struct BacklitIconBadge: View {
    public let systemName: String
    public let size: CGFloat
    public let isActive: Bool
    public let emitterAlignment: UnitPoint
    public let forceDarkGlass: Bool
    private let overridePalette: TaskatyPalette?

    public init(
        systemName: String,
        size: CGFloat = 28,
        isActive: Bool = true,
        emitterAlignment: UnitPoint = UnitPoint(x: 0.5, y: 0.28),
        forceDarkGlass: Bool = false,
        palette: TaskatyPalette? = nil
    ) {
        self.systemName = systemName
        self.size = size
        self.isActive = isActive
        self.emitterAlignment = emitterAlignment
        self.forceDarkGlass = forceDarkGlass
        self.overridePalette = palette
    }

    public var body: some View {
        let glyphSize = size * 0.46
        CustomBacklitIconBadge(
            size: size,
            isActive: isActive,
            emitterAlignment: emitterAlignment,
            forceDarkGlass: forceDarkGlass,
            palette: overridePalette
        ) {
            Image(systemName: systemName)
                .font(.system(size: glyphSize, weight: isActive ? .semibold : .medium))
        }
    }
}

// MARK: - Vertical Edge Light Bar (SmartShort-Inspired — White / Ice-Blue Only)

/// Crisp vertical luminous pill indicator flush to a sidebar edge with tight directional
/// inward light spill (white light by default, optional ice-blue — NEVER green).
public struct VerticalEdgeLightBar: View {
    @Environment(\.taskatyPalette) private var envPalette

    public let edge: HorizontalEdge
    public let height: CGFloat
    public let width: CGFloat
    public let bloomWidth: CGFloat
    public let isActive: Bool
    private let overridePalette: TaskatyPalette?

    public init(
        edge: HorizontalEdge = .leading,
        height: CGFloat = 22,
        width: CGFloat = 3,
        bloomWidth: CGFloat = 34,
        isActive: Bool = true,
        palette: TaskatyPalette? = nil
    ) {
        self.edge = edge
        self.height = height
        self.width = width
        self.bloomWidth = bloomWidth
        self.isActive = isActive
        self.overridePalette = palette
    }

    public var body: some View {
        let palette = overridePalette ?? envPalette

        ZStack(alignment: edge == .leading ? .leading : .trailing) {
            if isActive {
                // Tight directional radial bloom spilling inward from the bar
                if palette.isDark {
                    Ellipse()
                        .fill(
                            RadialGradient(
                                stops: [
                                    .init(color: palette.lightBloom.opacity(0.32), location: 0.0),
                                    .init(color: palette.lightBloom.opacity(0.11), location: 0.45),
                                    .init(color: .clear, location: 1.0)
                                ],
                                center: edge == .leading ? .leading : .trailing,
                                startRadius: 1,
                                endRadius: bloomWidth
                            )
                        )
                        .frame(width: bloomWidth, height: height * 1.9)
                        .allowsHitTesting(false)
                }

                // Crisp physical vertical luminous capsule emitter
                Capsule(style: .continuous)
                    .fill(palette.lightCore)
                    .frame(width: width, height: height)
                    .shadow(
                        color: palette.isDark ? palette.lightBloom.opacity(0.70) : .clear,
                        radius: 4,
                        x: edge == .leading ? 1.5 : -1.5,
                        y: 0
                    )
                    .transition(.opacity.combined(with: .scale(scale: 0.6, anchor: .center)))
            }
        }
        .frame(width: bloomWidth, height: height * 1.9, alignment: edge == .leading ? .leading : .trailing)
        .allowsHitTesting(false)
        .animation(TaskatyMetrics.springSnappy, value: isActive)
    }
}

// MARK: - Active Navigation Row Surface

/// SmartShort-inspired active sidebar row pill with subtle directional light spill
/// from the edge-light side and hairline specular border.
public struct ActiveNavRowBackground: View {
    @Environment(\.taskatyPalette) private var envPalette

    public let isActive: Bool
    public let isHovered: Bool
    public let lightEdge: HorizontalEdge
    public let cornerRadius: CGFloat
    private let overridePalette: TaskatyPalette?

    public init(
        isActive: Bool,
        isHovered: Bool = false,
        lightEdge: HorizontalEdge = .leading,
        cornerRadius: CGFloat = TaskatyMetrics.radiusRow,
        palette: TaskatyPalette? = nil
    ) {
        self.isActive = isActive
        self.isHovered = isHovered
        self.lightEdge = lightEdge
        self.cornerRadius = cornerRadius
        self.overridePalette = palette
    }

    public var body: some View {
        let palette = overridePalette ?? envPalette
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

        ZStack {
            if isActive {
                // Base dark/light elevated pill
                shape
                    .fill(
                        LinearGradient(
                            colors: palette.isDark
                                ? [Color(hex: 0x1E1E23), Color(hex: 0x16161A)]
                                : [palette.card, palette.panel],
                            startPoint: lightEdge == .leading ? .leading : .trailing,
                            endPoint: lightEdge == .leading ? .trailing : .leading
                        )
                    )

                // Directional inward radial light spill (pure white or ice-blue, zero green)
                if palette.isDark {
                    RadialGradient(
                        stops: [
                            .init(color: palette.lightBloom.opacity(0.18), location: 0.0),
                            .init(color: palette.lightBloom.opacity(0.06), location: 0.38),
                            .init(color: .clear, location: 0.85)
                        ],
                        center: lightEdge == .leading ? UnitPoint(x: 0.04, y: 0.5) : UnitPoint(x: 0.96, y: 0.5),
                        startRadius: 2,
                        endRadius: 110
                    )
                    .clipShape(shape)
                }

                // Hairline specular border
                shape
                    .strokeBorder(
                        LinearGradient(
                            colors: palette.isDark
                                ? [palette.specularTop.opacity(0.85), palette.hairline]
                                : [palette.hairlineStrong, palette.hairline],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 1
                    )
            } else if isHovered {
                shape
                    .fill(palette.interactive.opacity(palette.isDark ? 0.65 : 0.85))
                shape
                    .strokeBorder(palette.hairline.opacity(0.7), lineWidth: 1)
            }
        }
        .animation(TaskatyMetrics.easeHover, value: isActive)
        .animation(TaskatyMetrics.easeHover, value: isHovered)
    }
}

// MARK: - Corner Bracket Frame (`+ New task [⌘N]` APEX Reference)

/// Draws four minimal precision L-shaped corner brackets around a control.
public struct CornerBracketsShape: Shape {
    public var armLength: CGFloat

    public init(armLength: CGFloat = 6.5) {
        self.armLength = armLength
    }

    public var animatableData: CGFloat {
        get { armLength }
        set { armLength = newValue }
    }

    public func path(in rect: CGRect) -> Path {
        let len = min(armLength, rect.width * 0.4, rect.height * 0.4)
        var path = Path()

        // Top-left bracket
        path.move(to: CGPoint(x: rect.minX, y: rect.minY + len))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.minX + len, y: rect.minY))

        // Top-right bracket
        path.move(to: CGPoint(x: rect.maxX - len, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + len))

        // Bottom-right bracket
        path.move(to: CGPoint(x: rect.maxX, y: rect.maxY - len))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX - len, y: rect.maxY))

        // Bottom-left bracket
        path.move(to: CGPoint(x: rect.minX + len, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY - len))

        return path
    }
}

/// ViewModifier placing razor-crisp corner brackets around focused or primary action buttons.
public struct CornerBracketFrame: ViewModifier {
    @Environment(\.taskatyPalette) private var envPalette

    private let isVisible: Bool
    private let isHighlighted: Bool
    private let armLength: CGFloat
    private let lineWidth: CGFloat
    private let outset: CGFloat
    private let overridePalette: TaskatyPalette?

    public init(
        isVisible: Bool = true,
        isHighlighted: Bool = false,
        armLength: CGFloat = 6.5,
        lineWidth: CGFloat = 1.25,
        outset: CGFloat = 3.5,
        palette: TaskatyPalette? = nil
    ) {
        self.isVisible = isVisible
        self.isHighlighted = isHighlighted
        self.armLength = armLength
        self.lineWidth = lineWidth
        self.outset = outset
        self.overridePalette = palette
    }

    public func body(content: Content) -> some View {
        let palette = overridePalette ?? envPalette
        let effectiveOutset = isHighlighted ? outset + 1.0 : outset

        content
            .overlay {
                CornerBracketsShape(armLength: armLength)
                    .stroke(
                        isHighlighted ? palette.lightCore : palette.bracketStroke,
                        style: StrokeStyle(lineWidth: lineWidth, lineCap: .square, lineJoin: .miter)
                    )
                    .padding(-effectiveOutset)
                    .opacity(isVisible ? (isHighlighted ? 0.96 : 0.72) : 0.0)
                    .allowsHitTesting(false)
                    .animation(TaskatyMetrics.springSnappy, value: isHighlighted)
                    .animation(TaskatyMetrics.easeHover, value: isVisible)
            }
    }
}

public extension View {
    func cornerBracketFrame(
        isVisible: Bool = true,
        isHighlighted: Bool = false,
        armLength: CGFloat = 6.5,
        lineWidth: CGFloat = 1.25,
        outset: CGFloat = 3.5,
        palette: TaskatyPalette? = nil
    ) -> some View {
        modifier(
            CornerBracketFrame(
                isVisible: isVisible,
                isHighlighted: isHighlighted,
                armLength: armLength,
                lineWidth: lineWidth,
                outset: outset,
                palette: palette
            )
        )
    }
}

// MARK: - Original Taskaty Architectural Nav Light Surface (Frameless, No Box)

/// Original Taskaty main-menu row lighting treatment: completely frameless at rest,
/// illuminating with a volumetric white floor-glow + feathered recessed cove horizon filament
/// on hover, and an open-ended directional light wash + feathered horizon threads when active.
/// Strictly zero closed boxes, zero corner brackets, zero green light.
public struct TaskatyNavLightRowBackground: View {
    @Environment(\.taskatyPalette) private var envPalette

    public let isActive: Bool
    public let isHovered: Bool
    public let lightEdge: HorizontalEdge
    public let isNewTask: Bool
    private let overridePalette: TaskatyPalette?

    public init(
        isActive: Bool,
        isHovered: Bool = false,
        lightEdge: HorizontalEdge = .trailing,
        isNewTask: Bool = false,
        palette: TaskatyPalette? = nil
    ) {
        self.isActive = isActive
        self.isHovered = isHovered
        self.lightEdge = lightEdge
        self.isNewTask = isNewTask
        self.overridePalette = palette
    }

    public var body: some View {
        let palette = overridePalette ?? envPalette
        let edgeUnitX: CGFloat = lightEdge == .trailing ? 0.98 : 0.02
        let startPt: UnitPoint = lightEdge == .trailing ? .trailing : .leading
        let endPt: UnitPoint = lightEdge == .trailing ? .leading : .trailing

        ZStack {
            // 1. Resting whisper ONLY for primary "New task" action (subtle focal aura behind icon, no box)
            if isNewTask && !isActive && !isHovered {
                RadialGradient(
                    stops: [
                        .init(color: palette.lightBloom.opacity(palette.isDark ? 0.055 : 0.03), location: 0.0),
                        .init(color: .clear, location: 1.0)
                    ],
                    center: UnitPoint(x: 0.14, y: 0.5),
                    startRadius: 1,
                    endRadius: 68
                )
            }

            // 2. Active state: open-ended directional white light wash melting seamlessly into obsidian (NO box, NO hard band)
            if isActive {
                // Soft vertically-feathered conical light wash spilling from the edge pearl-and-filament emitter
                RadialGradient(
                    stops: [
                        .init(color: palette.lightEmitter.opacity(palette.isDark ? 0.24 : 0.08), location: 0.0),
                        .init(color: palette.lightBloom.opacity(palette.isDark ? 0.11 : 0.04), location: 0.32),
                        .init(color: palette.lightBloom.opacity(palette.isDark ? 0.035 : 0.012), location: 0.68),
                        .init(color: .clear, location: 1.0)
                    ],
                    center: UnitPoint(x: edgeUnitX, y: 0.5),
                    startRadius: 2,
                    endRadius: 155
                )
                .mask {
                    // Feather top & bottom smoothly so light melts into the sidebar with zero rectangular band edge
                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0.0),
                            .init(color: .white.opacity(0.65), location: 0.22),
                            .init(color: .white, location: 0.50),
                            .init(color: .white.opacity(0.65), location: 0.78),
                            .init(color: .clear, location: 1.0)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                }

                // Soft pool behind the leading icon uniting both focal points into one continuous light field
                RadialGradient(
                    stops: [
                        .init(color: palette.lightBloom.opacity(palette.isDark ? 0.12 : 0.045), location: 0.0),
                        .init(color: palette.lightBloom.opacity(palette.isDark ? 0.03 : 0.01), location: 0.55),
                        .init(color: .clear, location: 1.0)
                    ],
                    center: UnitPoint(x: 0.14, y: 0.5),
                    startRadius: 2,
                    endRadius: 68
                )

                // Single delicate feathered bottom horizon light thread anchoring the active item cleanly
                VStack(spacing: 0) {
                    Spacer(minLength: 0)
                    ZStack(alignment: .bottom) {
                        if palette.isDark {
                            Rectangle()
                                .fill(
                                    LinearGradient(
                                        stops: [
                                            .init(color: .clear, location: 0.0),
                                            .init(color: palette.lightCore.opacity(0.28), location: 0.06),
                                            .init(color: palette.lightBloom.opacity(0.14), location: 0.36),
                                            .init(color: .clear, location: 0.85)
                                        ],
                                        startPoint: startPt,
                                        endPoint: endPt
                                    )
                                )
                                .frame(height: 3.0)
                                .blur(radius: 2.5)
                        }

                        horizonFilament(
                            palette: palette,
                            peakOpacity: palette.isDark ? 0.42 : 0.24,
                            startPoint: startPt,
                            endPoint: endPt,
                            thickness: 1.0
                        )
                    }
                }
            }

            // 3. Hover state (frameless, zero box!): volumetric floor-glow + recessed bottom cove filament
            if isHovered {
                // Soft elliptical volumetric white light pool drifting across the row
                RadialGradient(
                    stops: [
                        .init(color: palette.lightBloom.opacity(palette.isDark ? (isActive ? 0.10 : 0.14) : 0.055), location: 0.0),
                        .init(color: palette.lightBloom.opacity(palette.isDark ? 0.05 : 0.02), location: 0.48),
                        .init(color: .clear, location: 1.0)
                    ],
                    center: UnitPoint(x: 0.24, y: 0.62),
                    startRadius: 4,
                    endRadius: 132
                )

                // Recessed bottom cove light filament: peaks beneath icon & label, feathers cleanly to 0% at both ends
                VStack(spacing: 0) {
                    Spacer(minLength: 0)
                    ZStack(alignment: .bottom) {
                        if palette.isDark {
                            // Subtle upward light mist rising off the recessed cove filament
                            Rectangle()
                                .fill(
                                    LinearGradient(
                                        stops: [
                                            .init(color: .clear, location: 0.0),
                                            .init(color: palette.lightBloom.opacity(0.24), location: 0.24),
                                            .init(color: palette.lightCore.opacity(0.32), location: 0.50),
                                            .init(color: palette.lightBloom.opacity(0.18), location: 0.78),
                                            .init(color: .clear, location: 1.0)
                                        ],
                                        startPoint: .leading,
                                        endPoint: .trailing
                                    )
                                )
                                .frame(height: 3.5)
                                .blur(radius: 3.0)
                        }

                        // Razor-thin 1pt feathered bottom light thread
                        Rectangle()
                            .fill(
                                LinearGradient(
                                    stops: [
                                        .init(color: .clear, location: 0.0),
                                        .init(color: palette.lightCore.opacity(palette.isDark ? 0.38 : 0.20), location: 0.20),
                                        .init(color: palette.lightCore.opacity(palette.isDark ? 0.62 : 0.34), location: 0.48),
                                        .init(color: palette.lightCore.opacity(palette.isDark ? 0.28 : 0.15), location: 0.80),
                                        .init(color: .clear, location: 1.0)
                                    ],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                            .frame(height: 1.0)
                    }
                }
                .transition(.opacity)
            }
        }
        .allowsHitTesting(false)
        .animation(TaskatyMetrics.easeHover, value: isHovered)
        .animation(TaskatyMetrics.springSnappy, value: isActive)
    }

    private func horizonFilament(
        palette: TaskatyPalette,
        peakOpacity: Double,
        startPoint: UnitPoint,
        endPoint: UnitPoint,
        thickness: CGFloat
    ) -> some View {
        Rectangle()
            .fill(
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0.0),
                        .init(color: palette.lightCore.opacity(peakOpacity), location: 0.08),
                        .init(color: palette.lightBloom.opacity(peakOpacity * 0.55), location: 0.42),
                        .init(color: palette.lightBloom.opacity(peakOpacity * 0.15), location: 0.76),
                        .init(color: .clear, location: 1.0)
                    ],
                    startPoint: startPoint,
                    endPoint: endPoint
                )
            )
            .frame(height: thickness)
    }
}

// MARK: - Original Taskaty Pearl-and-Filament Edge Light Emitter

/// Original Taskaty architectural edge light emitter: a precision glowing circular pearl
/// nested inside a razor-thin tapered light filament (echoing Taskaty's circular check-disc
/// identity), casting a soft conical white-light bloom inward into the active or hovered row.
public struct TaskatyEdgeLightEmitter: View {
    @Environment(\.taskatyPalette) private var envPalette

    public let edge: HorizontalEdge
    public let isActive: Bool
    public let isHovered: Bool
    public let height: CGFloat
    public let bloomWidth: CGFloat
    private let overridePalette: TaskatyPalette?

    public init(
        edge: HorizontalEdge = .trailing,
        isActive: Bool,
        isHovered: Bool = false,
        height: CGFloat = 26,
        bloomWidth: CGFloat = 38,
        palette: TaskatyPalette? = nil
    ) {
        self.edge = edge
        self.isActive = isActive
        self.isHovered = isHovered
        self.height = height
        self.bloomWidth = bloomWidth
        self.overridePalette = palette
    }

    public var body: some View {
        let palette = overridePalette ?? envPalette
        let visible = isActive || isHovered
        let filamentHeight: CGFloat = isActive ? height : height * 0.62
        let pearlSize: CGFloat = isActive ? 4.2 : 2.8
        let intensity: Double = isActive ? 1.0 : (isHovered ? 0.58 : 0.0)

        ZStack(alignment: edge == .leading ? .leading : .trailing) {
            if visible {
                // Soft conical inward white-light bloom (pure feathered radial, zero oval hard edge)
                if palette.isDark {
                    let maxRadius = min(bloomWidth, height * 0.92)
                    Rectangle()
                        .fill(
                            RadialGradient(
                                stops: [
                                    .init(color: palette.lightEmitter.opacity(0.42 * intensity), location: 0.0),
                                    .init(color: palette.lightBloom.opacity(0.15 * intensity), location: 0.38),
                                    .init(color: palette.lightBloom.opacity(0.03 * intensity), location: 0.72),
                                    .init(color: .clear, location: 1.0)
                                ],
                                center: edge == .leading ? .leading : .trailing,
                                startRadius: 0.5,
                                endRadius: maxRadius
                            )
                        )
                        .frame(width: bloomWidth, height: height * 1.9)
                        .allowsHitTesting(false)
                }

                // Tapered hairline light filament + centered luminous pearl
                ZStack {
                    // Tapered vertical filament (fades cleanly to 0% at top and bottom tips)
                    Capsule(style: .continuous)
                        .fill(
                            LinearGradient(
                                stops: [
                                    .init(color: .clear, location: 0.0),
                                    .init(color: palette.lightBloom.opacity(0.55 * intensity), location: 0.25),
                                    .init(color: palette.lightCore.opacity(0.95 * intensity), location: 0.50),
                                    .init(color: palette.lightBloom.opacity(0.55 * intensity), location: 0.75),
                                    .init(color: .clear, location: 1.0)
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .frame(width: 1.5, height: filamentHeight)

                    // Precision glowing pearl focal point
                    Circle()
                        .fill(palette.lightCore.opacity(intensity))
                        .frame(width: pearlSize, height: pearlSize)
                        .shadow(
                            color: palette.isDark ? palette.lightCore.opacity(0.95 * intensity) : .clear,
                            radius: isActive ? 4.5 : 2.5,
                            x: edge == .leading ? 1.0 : -1.0,
                            y: 0
                        )
                }
                .padding(edge == .leading ? .leading : .trailing, 1.5)
                .transition(.opacity.combined(with: .scale(scale: 0.65, anchor: .center)))
            }
        }
        .frame(width: bloomWidth, height: height * 1.85, alignment: edge == .leading ? .leading : .trailing)
        .allowsHitTesting(false)
        .animation(TaskatyMetrics.springSnappy, value: isActive)
        .animation(TaskatyMetrics.easeHover, value: isHovered)
    }
}

// MARK: - Keycap Shortcut Pill (`⌘ N`)

/// Precision macOS shortcut keycap pill matching the `+ New task [⌘ N]` reference.
public struct KeycapBadge: View {
    @Environment(\.taskatyPalette) private var envPalette

    public let label: String
    private let overridePalette: TaskatyPalette?

    public init(_ label: String, palette: TaskatyPalette? = nil) {
        self.label = label
        self.overridePalette = palette
    }

    public var body: some View {
        let palette = overridePalette ?? envPalette
        let shape = RoundedRectangle(cornerRadius: TaskatyMetrics.radiusKeycap, style: .continuous)

        Text(label)
            .font(TaskatyTypography.keycap)
            .foregroundStyle(palette.textSecondary)
            .padding(.horizontal, 6)
            .padding(.vertical, 2.5)
            .background {
                shape.fill(palette.keycapFill)
            }
            .overlay {
                shape.strokeBorder(palette.hairlineStrong, lineWidth: 0.75)
            }
    }
}
