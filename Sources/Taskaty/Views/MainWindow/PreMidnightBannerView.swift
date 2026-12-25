import SwiftUI
import TaskatyCore

// MARK: - Pre-Midnight Alert Banner

/// Compact smoked-glass prompt shown when a `.thisDay` task is added within the final
/// hours before 12:00 AM, offering a one-click switch to a full 24-hour window.
public struct PreMidnightBannerView: View {
    @Environment(\.taskatyPalette) private var palette
    @Environment(\.taskatyLanguage) private var language

    public let prompt: PreMidnightPrompt
    public let onSwitchTo24h: () -> Void
    public let onDismiss: () -> Void

    @ViewState private var isPrimaryHovered = false
    @ViewState private var isDismissHovered = false

    private var l10n: TaskatyL10n { TaskatyL10n(language) }

    public init(
        prompt: PreMidnightPrompt,
        onSwitchTo24h: @escaping () -> Void,
        onDismiss: @escaping () -> Void
    ) {
        self.prompt = prompt
        self.onSwitchTo24h = onSwitchTo24h
        self.onDismiss = onDismiss
    }

    public var body: some View {
        HStack(spacing: 12) {
            BacklitIconBadge(
                systemName: "clock.badge.exclamationmark",
                size: 28,
                isActive: true,
                emitterAlignment: UnitPoint(x: 0.5, y: 0.25)
            )

            VStack(alignment: .leading, spacing: 2) {
                Text(l10n.isArabic
                     ? "متبقي أقل من \(prompt.formattedRemaining) حتى منتصف الليل"
                     : "Less than \(prompt.formattedRemaining) until 12:00 AM")
                    .font(TaskatyTypography.taskTitleMedium)
                    .foregroundStyle(palette.textPrimary)

                Text(l10n.preMidnightBody(prompt.taskTitle))
                    .font(TaskatyTypography.caption)
                    .foregroundStyle(palette.textSecondary)
                    .lineLimit(2)
            }

            Spacer(minLength: 8)

            HStack(spacing: 8) {
                Button(action: onDismiss) {
                    Text(l10n.keepThisDay)
                        .font(TaskatyTypography.caption.weight(.medium))
                        .foregroundStyle(isDismissHovered ? palette.textPrimary : palette.textSecondary)
                        .padding(.horizontal, 10)
                        .frame(height: 28)
                        .background {
                            RoundedRectangle(cornerRadius: TaskatyMetrics.radiusPill, style: .continuous)
                                .fill(isDismissHovered ? palette.interactive : Color.clear)
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { hovering in
                    withAnimation(TaskatyMetrics.easeHover) {
                        isDismissHovered = hovering
                    }
                }

                Button(action: onSwitchTo24h) {
                    Text(l10n.switchTo24h)
                        .font(TaskatyTypography.caption.weight(.semibold))
                        .foregroundStyle(palette.isDark ? Color(hex: 0x0E0E10) : Color(hex: 0xFDFBF7))
                        .padding(.horizontal, 12)
                        .frame(height: 28)
                        .background {
                            RoundedRectangle(cornerRadius: TaskatyMetrics.radiusPill, style: .continuous)
                                .fill(
                                    palette.isDark
                                        ? (isPrimaryHovered ? Color.white : palette.lightCore.opacity(0.92))
                                        : (isPrimaryHovered ? Color(hex: 0x2F2C29) : palette.textPrimary)
                                )
                        }
                        .shadow(
                            color: palette.isDark ? palette.lightBloom.opacity(isPrimaryHovered ? 0.35 : 0.18) : .clear,
                            radius: 5,
                            x: 0,
                            y: 0
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { hovering in
                    withAnimation(TaskatyMetrics.easeHover) {
                        isPrimaryHovered = hovering
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .smokedGlassSurface(cornerRadius: TaskatyMetrics.radiusPanel, elevated: true)
        .overlay {
            RoundedRectangle(cornerRadius: TaskatyMetrics.radiusPanel, style: .continuous)
                .strokeBorder(palette.warning.opacity(palette.isDark ? 0.28 : 0.34), lineWidth: 1)
                .allowsHitTesting(false)
        }
        .transition(.move(edge: .top).combined(with: .opacity))
    }
}
