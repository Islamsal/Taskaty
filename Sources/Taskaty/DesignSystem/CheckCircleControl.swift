import SwiftUI
import TaskatyCore

// MARK: - Animated Checkmark Path

private struct CheckmarkGlyphPath: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let w = rect.width
        let h = rect.height
        path.move(to: CGPoint(x: w * 0.22, y: h * 0.53))
        path.addLine(to: CGPoint(x: w * 0.43, y: h * 0.74))
        path.addLine(to: CGPoint(x: w * 0.80, y: h * 0.30))
        return path
    }
}

// MARK: - Tactile Check Circle Control

/// Tactile check circle control (`18pt` visual diameter, `34pt` touch/trackpad hit target).
/// Unchecked: crisp `1.5pt` stroke circle with subtle hover halo.
/// Checked: solid off-white (dark) or deep charcoal (light) fill with animated drawn checkmark,
/// tight backlit rim halo, and spring pop.
public struct CheckCircleControl: View {
    @Environment(\.taskatyPalette) private var envPalette

    public let isChecked: Bool
    public let size: CGFloat
    public let hitTargetSize: CGFloat
    public let accessibilityLabelText: String
    public let action: () -> Void
    private let overridePalette: TaskatyPalette?

    @ViewState private var isHovered = false
    @ViewState private var isPressed = false
    @ViewState private var checkmarkTrim: CGFloat

    public init(
        isChecked: Bool,
        size: CGFloat = 18,
        hitTargetSize: CGFloat = TaskatyMetrics.minHitTarget,
        accessibilityLabel: String = "Toggle task completion",
        palette: TaskatyPalette? = nil,
        action: @escaping () -> Void
    ) {
        self.isChecked = isChecked
        self.size = size
        self.hitTargetSize = hitTargetSize
        self.accessibilityLabelText = accessibilityLabel
        self.overridePalette = palette
        self.action = action
        self._checkmarkTrim = State(initialValue: isChecked ? 1.0 : 0.0)
    }

    public var body: some View {
        let palette = overridePalette ?? envPalette

        Button {
            action()
        } label: {
            ZStack {
                // Subtle backlit rim halo when checked (dark theme)
                if isChecked && palette.isDark {
                    Circle()
                        .fill(palette.lightBloom.opacity(0.24))
                        .frame(width: size + 6, height: size + 6)
                        .blur(radius: 3.5)
                        .transition(.opacity)
                }

                // Subtle inner hover halo when unchecked
                if !isChecked && isHovered {
                    Circle()
                        .fill(palette.isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.05))
                        .frame(width: size, height: size)
                        .transition(.opacity)
                }

                // Primary circle body
                if isChecked {
                    Circle()
                        .fill(palette.checkFillChecked)
                        .frame(width: size, height: size)
                        .overlay {
                            Circle()
                                .strokeBorder(
                                    palette.isDark ? Color.white.opacity(0.45) : Color.black.opacity(0.10),
                                    lineWidth: 0.75
                                )
                        }
                        .shadow(
                            color: palette.isDark ? palette.lightBloom.opacity(0.35) : Color.black.opacity(0.10),
                            radius: palette.isDark ? 3 : 1.5,
                            x: 0,
                            y: palette.isDark ? 0 : 1
                        )
                } else {
                    Circle()
                        .strokeBorder(
                            isHovered ? palette.checkStrokeHover : palette.checkStrokeUnchecked,
                            lineWidth: 1.5
                        )
                        .frame(width: size, height: size)
                }

                // Animated drawn checkmark
                CheckmarkGlyphPath()
                    .trim(from: 0, to: checkmarkTrim)
                    .stroke(
                        palette.checkGlyphChecked,
                        style: StrokeStyle(
                            lineWidth: max(1.6, size * 0.105),
                            lineCap: .round,
                            lineJoin: .round
                        )
                    )
                    .frame(width: size * 0.78, height: size * 0.78)
                    .opacity(isChecked ? 1 : 0)
            }
            .scaleEffect(isPressed ? 0.86 : (isHovered ? 1.05 : 1.0))
            .frame(width: hitTargetSize, height: hitTargetSize)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(TaskatyMetrics.easeHover) {
                isHovered = hovering
            }
        }
        .simultaneousGesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in
                    if !isPressed {
                        withAnimation(.easeOut(duration: 0.08)) { isPressed = true }
                    }
                }
                .onEnded { _ in
                    withAnimation(TaskatyMetrics.springSnappy) { isPressed = false }
                }
        )
        .onChange(of: isChecked) { _, newValue in
            if newValue {
                checkmarkTrim = 0
                withAnimation(TaskatyMetrics.springTactile) {
                    checkmarkTrim = 1
                }
            } else {
                withAnimation(.easeOut(duration: 0.14)) {
                    checkmarkTrim = 0
                }
            }
        }
        .animation(TaskatyMetrics.springSnappy, value: isChecked)
        .accessibilityLabel(accessibilityLabelText)
        .accessibilityValue(isChecked ? "Completed" : "Not completed")
        .accessibilityAddTraits(.isButton)
    }
}
