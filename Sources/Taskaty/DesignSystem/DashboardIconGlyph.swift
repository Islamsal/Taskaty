import SwiftUI
import TaskatyCore

// MARK: - Bespoke Dashboard Vector Glyph (Cadence Grid — 3×3 Micro-Matrix)

/// Winning bespoke Dashboard vector glyph for Taskaty's Main Menu ("Cadence Grid"):
/// a 3×3 rounded micro-matrix with stepped monochrome luminance cells echoing Taskaty's
/// 52-week GitHub-style consistency heatmap. Crisp at 26pt sidebar scale across Dark
/// White-Light, Dark Ice-Blue, and Light Warm-Ivory with zero green.
public struct DashboardIconGlyph: View {
    public let size: CGFloat
    public let isActive: Bool

    private static let cellOffsets: [CGFloat] = [3.8, 9.9, 16.0]
    private static let cellOpacities: [[Double]] = [
        [0.34, 0.72, 1.00],
        [0.72, 1.00, 0.52],
        [1.00, 0.34, 0.78]
    ]

    public init(
        size: CGFloat = 13.5,
        isActive: Bool = true
    ) {
        self.size = size
        self.isActive = isActive
    }

    public var body: some View {
        GeometryReader { proxy in
            let s = min(proxy.size.width, proxy.size.height)
            let scale = s / 24.0
            let cellSize = 4.2 * scale
            let corner = 1.2 * scale

            ZStack {
                ForEach(0..<3, id: \.self) { row in
                    ForEach(0..<3, id: \.self) { col in
                        let rect = CGRect(
                            x: Self.cellOffsets[col] * scale,
                            y: Self.cellOffsets[row] * scale,
                            width: cellSize,
                            height: cellSize
                        )
                        let baseOpacity = Self.cellOpacities[row][col]
                        let effectiveOpacity = isActive ? baseOpacity : max(0.32, baseOpacity * 0.92)

                        Path { path in
                            path.addRoundedRect(
                                in: rect,
                                cornerSize: CGSize(width: corner, height: corner),
                                style: .continuous
                            )
                        }
                        .fill(.primary.opacity(effectiveOpacity))
                    }
                }
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

// MARK: - Bespoke Dashboard Backlit Icon Badge

/// Drop-in Main Menu badge for the Dashboard route using the chosen Cadence Grid vector glyph
/// inside Taskaty's outward-fading backlit matte squircle tile (matching `BacklitIconBadge` 1:1).
public struct DashboardBacklitIconBadge: View {
    public let size: CGFloat
    public let isActive: Bool
    public let emitterAlignment: UnitPoint
    public let forceDarkGlass: Bool
    private let overridePalette: TaskatyPalette?

    public init(
        size: CGFloat = 26,
        isActive: Bool = true,
        emitterAlignment: UnitPoint = UnitPoint(x: 0.5, y: 0.28),
        forceDarkGlass: Bool = false,
        palette: TaskatyPalette? = nil
    ) {
        self.size = size
        self.isActive = isActive
        self.emitterAlignment = emitterAlignment
        self.forceDarkGlass = forceDarkGlass
        self.overridePalette = palette
    }

    public var body: some View {
        let glyphSize = size * 0.56
        CustomBacklitIconBadge(
            size: size,
            isActive: isActive,
            emitterAlignment: emitterAlignment,
            forceDarkGlass: forceDarkGlass,
            palette: overridePalette
        ) {
            DashboardIconGlyph(
                size: glyphSize,
                isActive: isActive
            )
        }
    }
}
