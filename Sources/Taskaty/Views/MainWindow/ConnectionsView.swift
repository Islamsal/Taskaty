import SwiftUI
import TaskatyCore

// MARK: - Connections View

/// Ultra-minimal smoked-glass integrations canvas showing four thoughtfully scoped
/// upcoming local integrations with understated "Coming Soon" pills — zero fake logins.
public struct ConnectionsView: View {
    @Environment(\.taskatyPalette) private var palette

    public let store: TaskStore

    private struct IntegrationItem: Identifiable {
        let id: String
        let name: String
        let description: String
        let iconName: String
    }

    private let integrations: [IntegrationItem] = [
        IntegrationItem(
            id: "reminders",
            name: "Apple Reminders",
            description: "Two-way sync with Today lists and local macOS alerts.",
            iconName: "checklist"
        ),
        IntegrationItem(
            id: "calendar",
            name: "Apple Calendar",
            description: "See open blocks beside your daily tasks and 24h windows.",
            iconName: "calendar"
        ),
        IntegrationItem(
            id: "shortcuts",
            name: "macOS Shortcuts",
            description: "Add tasks, toggle steps, and trigger island check-ins via automations.",
            iconName: "command"
        ),
        IntegrationItem(
            id: "notion",
            name: "Notion",
            description: "Pull selected daily pages into Taskaty without clutter.",
            iconName: "doc.text"
        )
    ]

    public init(store: TaskStore) {
        self.store = store
    }

    private var leftHeaderPadding: CGFloat {
        store.settings.sidebarPosition == .right ? 84 : 26
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 12) {
                Text("Connections")
                    .font(TaskatyTypography.windowTitle)
                    .foregroundStyle(palette.textPrimary)

                Spacer()

                Text("Local-first")
                    .font(TaskatyTypography.micro)
                    .foregroundStyle(palette.textTertiary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .background {
                        RoundedRectangle(cornerRadius: TaskatyMetrics.radiusKeycap, style: .continuous)
                            .fill(palette.card)
                    }
                    .overlay {
                        RoundedRectangle(cornerRadius: TaskatyMetrics.radiusKeycap, style: .continuous)
                            .strokeBorder(palette.hairline, lineWidth: 0.75)
                    }
            }
            .padding(.leading, leftHeaderPadding)
            .padding(.trailing, 26)
            .frame(height: 60)
            .background(palette.canvas)

            Rectangle()
                .fill(palette.hairline)
                .frame(height: 1)

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text("All tasks currently stay private and local on your Mac. Optional connections are planned for a future update.")
                        .font(TaskatyTypography.caption)
                        .foregroundStyle(palette.textSecondary)

                    LazyVGrid(
                        columns: [
                            GridItem(.flexible(minimum: 220), spacing: 14),
                            GridItem(.flexible(minimum: 220), spacing: 14)
                        ],
                        spacing: 14
                    ) {
                        ForEach(integrations) { item in
                            integrationCard(item)
                        }
                    }
                }
                .padding(.horizontal, 26)
                .padding(.vertical, 22)
                .frame(maxWidth: 820, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .center)
            }
        }
    }

    private func integrationCard(_ item: IntegrationItem) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 10) {
                BacklitIconBadge(
                    systemName: item.iconName,
                    size: 34,
                    isActive: true,
                    emitterAlignment: UnitPoint(x: 0.5, y: 0.25)
                )

                Spacer()

                Text("Coming Soon")
                    .font(TaskatyTypography.micro)
                    .foregroundStyle(palette.textTertiary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .background {
                        RoundedRectangle(cornerRadius: TaskatyMetrics.radiusKeycap, style: .continuous)
                            .fill(palette.interactive)
                    }
                    .overlay {
                        RoundedRectangle(cornerRadius: TaskatyMetrics.radiusKeycap, style: .continuous)
                            .strokeBorder(palette.hairline, lineWidth: 0.75)
                    }
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(item.name)
                    .font(TaskatyTypography.taskTitleMedium)
                    .foregroundStyle(palette.textPrimary)

                Text(item.description)
                    .font(TaskatyTypography.caption)
                    .foregroundStyle(palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 126, alignment: .topLeading)
        .smokedGlassSurface(cornerRadius: TaskatyMetrics.radiusPanel, elevated: false)
    }
}
