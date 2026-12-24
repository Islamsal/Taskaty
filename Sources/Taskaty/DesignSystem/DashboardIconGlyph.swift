import SwiftUI
import TaskatyCore

// MARK: - Bespoke Dashboard Vector Glyph (Horizon Bars — 3 Staggered Cadence Pillars)

/// Winning bespoke Dashboard vector glyph for Taskaty's Main Menu ("Horizon Bars"):
/// three staggered rounded monochrome cadence pillars anchored above a whisper-thin
/// horizon baseline. Selected from the 5-icon exploration (`Prototypes/dashboard-icons.html`)
/// for instantaneous semantic clarity at 26pt badge scale and optical balance alongside
/// `+ New task`, `Connections`, and `Profile`.
public struct DashboardIconGlyph: View {
    public let size: CGFloat
    public let isActive: Bool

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

            let baselineY = 19.2 * scale
            let baselineLineWidth = max(1.0, 1.45 * scale)

            let barWidth = 3.5 * scale
            let barRadius = 1.25 * scale
            let bottomY = 17.2 * scale

            let leftBar = CGRect(x: 4.5 * scale, y: 11.2 * scale, width: barWidth, height: bottomY - 11.2 * scale)
            let midBar = CGRect(x: 10.25 * scale, y: 5.0 * scale, width: barWidth, height: bottomY - 5.0 * scale)
            let rightBar = CGRect(x: 16.0 * scale, y: 8.2 * scale, width: barWidth, height: bottomY - 8.2 * scale)

            ZStack {
                // Quiet horizon baseline
                Path { path in
                    path.move(to: CGPoint(x: 3.4 * scale, y: baselineY))
                    path.addLine(to: CGPoint(x: 20.6 * scale, y: baselineY))
                }
                .stroke(
                    .primary.opacity(isActive ? 0.44 : 0.36),
                    style: StrokeStyle(lineWidth: baselineLineWidth, lineCap: .round)
                )

                // Left cadence pillar (medium luminance)
                Path { path in
                    path.addRoundedRect(in: leftBar, cornerSize: CGSize(width: barRadius, height: barRadius), style: .continuous)
                }
                .fill(.primary.opacity(isActive ? 0.64 : 0.58))

                // Center hero pillar (full luminance)
                Path { path in
                    path.addRoundedRect(in: midBar, cornerSize: CGSize(width: barRadius, height: barRadius), style: .continuous)
                }
                .fill(.primary.opacity(1.0))

                // Right cadence pillar (high luminance)
                Path { path in
                    path.addRoundedRect(in: rightBar, cornerSize: CGSize(width: barRadius, height: barRadius), style: .continuous)
                }
                .fill(.primary.opacity(isActive ? 0.84 : 0.76))
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

// MARK: - Bespoke Dashboard Backlit Icon Badge

/// Drop-in Main Menu badge for the Dashboard route using the chosen Horizon Bars vector glyph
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
