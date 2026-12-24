import SwiftUI
import TaskatyCore

// MARK: - Notion-Style 6-Dot Grip Icon (`⋮⋮` — 2 Columns × 3 Rows)

/// Exact Notion-style "3 on top of 3" 6-dot handle glyph (`2 columns × 3 rows` of `2.5pt` circles).
public struct NotionGripGlyph: View {
    public let dotSize: CGFloat
    public let columnSpacing: CGFloat
    public let rowSpacing: CGFloat
    public let color: Color

    public init(
        dotSize: CGFloat = 2.5,
        columnSpacing: CGFloat = 2.6,
        rowSpacing: CGFloat = 2.6,
        color: Color = .secondary
    ) {
        self.dotSize = dotSize
        self.columnSpacing = columnSpacing
        self.rowSpacing = rowSpacing
        self.color = color
    }

    public var body: some View {
        VStack(spacing: rowSpacing) {
            ForEach(0..<3, id: \.self) { _ in
                HStack(spacing: columnSpacing) {
                    Circle()
                        .fill(color)
                        .frame(width: dotSize, height: dotSize)
                    Circle()
                        .fill(color)
                        .frame(width: dotSize, height: dotSize)
                }
            }
        }
    }
}

// MARK: - Notion-Style 6-Dot Grip Button

/// Tactile Notion-style 6-dot grip button (`26×26pt` visual hover pill inside a `34×34pt` hit target).
/// Strictly hover-only by default (`restingOpacity = 0.0`): 100% invisible at rest, gliding smoothly
/// in on hover-in (or while its customization popover is active) and retracting cleanly on hover-out.
public struct NotionGripButton: View {
    @Environment(\.taskatyPalette) private var envPalette

    public let isRowHovered: Bool
    public let isActive: Bool
    public let restingOpacity: Double
    public let hitTargetSize: CGFloat
    public let accessibilityLabelText: String
    public let action: () -> Void
    private let overridePalette: TaskatyPalette?

    @ViewState private var isDirectlyHovered = false

    public init(
        isRowHovered: Bool,
        isActive: Bool = false,
        restingOpacity: Double = 0.0,
        hitTargetSize: CGFloat = TaskatyMetrics.minHitTarget,
        accessibilityLabel: String = "Task options",
        palette: TaskatyPalette? = nil,
        action: @escaping () -> Void
    ) {
        self.isRowHovered = isRowHovered
        self.isActive = isActive
        self.restingOpacity = restingOpacity
        self.hitTargetSize = hitTargetSize
        self.accessibilityLabelText = accessibilityLabel
        self.overridePalette = palette
        self.action = action
    }

    public var body: some View {
        let palette = overridePalette ?? envPalette
        let highlighted = isDirectlyHovered || isActive
        let isShown = isRowHovered || highlighted
        let containerOpacity: Double = highlighted ? 1.0 : (isRowHovered ? 0.78 : restingOpacity)
        let pillShape = RoundedRectangle(cornerRadius: 6.5, style: .continuous)

        Button(action: action) {
            ZStack {
                if highlighted {
                    pillShape
                        .fill(palette.interactiveHover)
                        .frame(width: 26, height: 26)
                        .overlay {
                            pillShape
                                .strokeBorder(palette.hairlineStrong, lineWidth: 0.75)
                        }
                } else if isRowHovered {
                    pillShape
                        .fill(palette.interactive.opacity(0.45))
                        .frame(width: 26, height: 26)
                }

                NotionGripGlyph(
                    dotSize: 2.5,
                    columnSpacing: 2.6,
                    rowSpacing: 2.6,
                    color: highlighted ? palette.textPrimary : palette.textSecondary
                )
            }
            .opacity(containerOpacity)
            .scaleEffect(isShown ? 1.0 : 0.84)
            .offset(x: isShown ? 0 : 4)
            .frame(width: hitTargetSize, height: hitTargetSize)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .allowsHitTesting(isShown || restingOpacity > 0)
        .onHover { hovering in
            withAnimation(TaskatyMetrics.easeHover) {
                isDirectlyHovered = hovering
            }
        }
        .animation(TaskatyMetrics.springSnappy, value: isRowHovered)
        .animation(TaskatyMetrics.springSnappy, value: isActive)
        .animation(TaskatyMetrics.easeHover, value: isDirectlyHovered)
        .accessibilityLabel(accessibilityLabelText)
        .accessibilityAddTraits(.isButton)
    }
}

// MARK: - Menu Label Variant

/// Visual label matching `NotionGripButton` for use inside SwiftUI `Menu` labels directly.
public struct NotionGripMenuLabel: View {
    @Environment(\.taskatyPalette) private var envPalette

    public let isRowHovered: Bool
    public let isHovered: Bool
    public let restingOpacity: Double
    private let overridePalette: TaskatyPalette?

    public init(
        isRowHovered: Bool,
        isHovered: Bool = false,
        restingOpacity: Double = 0.0,
        palette: TaskatyPalette? = nil
    ) {
        self.isRowHovered = isRowHovered
        self.isHovered = isHovered
        self.restingOpacity = restingOpacity
        self.overridePalette = palette
    }

    public var body: some View {
        let palette = overridePalette ?? envPalette
        let pillShape = RoundedRectangle(cornerRadius: 6.5, style: .continuous)
        let isShown = isRowHovered || isHovered
        let containerOpacity: Double = isHovered ? 1.0 : (isRowHovered ? 0.78 : restingOpacity)

        ZStack {
            if isHovered {
                pillShape
                    .fill(palette.interactiveHover)
                    .frame(width: 26, height: 26)
                    .overlay {
                        pillShape.strokeBorder(palette.hairlineStrong, lineWidth: 0.75)
                    }
            } else if isRowHovered {
                pillShape
                    .fill(palette.interactive.opacity(0.42))
                    .frame(width: 26, height: 26)
            }

            NotionGripGlyph(
                dotSize: 2.5,
                columnSpacing: 2.6,
                rowSpacing: 2.6,
                color: isHovered ? palette.textPrimary : palette.textSecondary
            )
        }
        .opacity(containerOpacity)
        .scaleEffect(isShown ? 1.0 : 0.84)
        .offset(x: isShown ? 0 : 4)
        .frame(width: TaskatyMetrics.minHitTarget, height: TaskatyMetrics.minHitTarget)
        .contentShape(Rectangle())
        .animation(TaskatyMetrics.springSnappy, value: isRowHovered)
        .animation(TaskatyMetrics.easeHover, value: isHovered)
    }
}
