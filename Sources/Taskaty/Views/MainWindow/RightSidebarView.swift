import SwiftUI
import TaskatyCore

// MARK: - Minimal Utility Sidebar (Right by Default, Left Optional)

/// Strictly minimal navigation sidebar featuring Taskaty's original frameless
/// cove-and-pearl white-light hover & active system (zero closed boxes, zero corner brackets).
/// Contains ONLY three items:
/// 1. `New task [⌘N]`
/// 2. `Connections`
/// 3. `Profile` (anchored to the very bottom above a hairline divider)
public struct RightSidebarView: View {
    @Environment(\.taskatyPalette) private var palette

    let store: TaskStore
    @Binding var selectedRoute: MainWindowRoute
    let outerEdge: HorizontalEdge
    let isNewTaskHighlighted: Bool
    let onBrandTap: () -> Void
    let onNewTaskTap: () -> Void

    @ViewState private var hoveredItem: SidebarHoverTarget?

    private enum SidebarHoverTarget: Equatable {
        case brand
        case newTask
        case dashboard
        case connections
        case profile
    }

    private var headerHeight: CGFloat {
        60
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            brandHeader
                .padding(.top, outerEdge == .leading ? 22 : 0)
                .padding(.horizontal, 14)
                .frame(height: outerEdge == .leading ? 82 : headerHeight, alignment: .center)

            Rectangle()
                .fill(palette.hairline)
                .frame(height: 1)

            // Main Menu — New task, Dashboard, Connections
            VStack(alignment: .leading, spacing: 6) {
                Text("Main Menu")
                    .taskatySectionLabel(palette: palette)
                    .padding(.horizontal, 18)
                    .padding(.top, 16)
                    .padding(.bottom, 4)

                newTaskRow
                dashboardRow
                connectionsRow
            }

            Spacer(minLength: 16)

            // Profile pinned cleanly to the very bottom
            Rectangle()
                .fill(palette.hairline)
                .frame(height: 1)

            profileRow
                .padding(.vertical, 12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(palette.sidebar)
    }

    // MARK: - Brand Header

    private var brandHeader: some View {
        Button(action: onBrandTap) {
            HStack(spacing: 10) {
                TaskatyBrandIcon(size: 28, config: store.settings.appIcon)

                Text("Taskaty")
                    .font(TaskatyTypography.sidebarBrand)
                    .foregroundStyle(palette.textPrimary)

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .background {
                RoundedRectangle(cornerRadius: TaskatyMetrics.radiusRow, style: .continuous)
                    .fill(hoveredItem == .brand ? palette.interactive.opacity(0.45) : Color.clear)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(TaskatyMetrics.easeHover) {
                hoveredItem = hovering ? .brand : (hoveredItem == .brand ? nil : hoveredItem)
            }
        }
        .accessibilityLabel("Taskaty — Go to Tasks for Today")
    }

    // MARK: - 1. New Task Row (Original Frameless White-Light Wash + Edge Pearl Emitter)

    private var newTaskRow: some View {
        let isActive = selectedRoute == .today
        let isHovered = hoveredItem == .newTask
        let visuallyActive = isActive || isNewTaskHighlighted

        return ZStack(alignment: outerEdge == .trailing ? .trailing : .leading) {
            Button(action: onNewTaskTap) {
                HStack(spacing: 10) {
                    BacklitIconBadge(
                        systemName: "plus",
                        size: 26,
                        isActive: visuallyActive || isHovered,
                        emitterAlignment: outerEdge == .trailing
                            ? UnitPoint(x: 0.72, y: 0.22)
                            : UnitPoint(x: 0.28, y: 0.22)
                    )

                    Text("New task")
                        .font(TaskatyTypography.sidebarItem)
                        .foregroundStyle(
                            (visuallyActive || isHovered)
                                ? palette.textPrimary
                                : palette.textSecondary
                        )

                    Spacer(minLength: 4)

                    KeycapBadge("⌘N")
                }
                .padding(.horizontal, 18)
                .frame(height: 42)
                .background {
                    TaskatyNavLightRowBackground(
                        isActive: visuallyActive,
                        isHovered: isHovered,
                        lightEdge: outerEdge,
                        isNewTask: true
                    )
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hovering in
                withAnimation(TaskatyMetrics.easeHover) {
                    hoveredItem = hovering ? .newTask : (hoveredItem == .newTask ? nil : hoveredItem)
                }
            }
            .accessibilityLabel("New task (Command N)")

            TaskatyEdgeLightEmitter(
                edge: outerEdge,
                isActive: visuallyActive,
                isHovered: isHovered,
                height: 26,
                bloomWidth: 38
            )
        }
        .frame(height: 44)
    }

    // MARK: - 2. Dashboard Row (Bespoke Horizon Bars Icon)

    private var dashboardRow: some View {
        let isActive = selectedRoute == .dashboard
        let isHovered = hoveredItem == .dashboard

        return ZStack(alignment: outerEdge == .trailing ? .trailing : .leading) {
            Button {
                withAnimation(TaskatyMetrics.easeHover) {
                    selectedRoute = .dashboard
                }
            } label: {
                HStack(spacing: 10) {
                    DashboardBacklitIconBadge(
                        size: 26,
                        isActive: isActive || isHovered,
                        emitterAlignment: outerEdge == .trailing
                            ? UnitPoint(x: 0.72, y: 0.28)
                            : UnitPoint(x: 0.28, y: 0.28)
                    )

                    Text("Dashboard")
                        .font(TaskatyTypography.sidebarItem)
                        .foregroundStyle(isActive || isHovered ? palette.textPrimary : palette.textSecondary)

                    Spacer(minLength: 4)

                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(isActive || isHovered ? palette.textSecondary : palette.textMuted)
                }
                .padding(.horizontal, 18)
                .frame(height: 42)
                .background {
                    TaskatyNavLightRowBackground(
                        isActive: isActive,
                        isHovered: isHovered,
                        lightEdge: outerEdge,
                        isNewTask: false
                    )
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hovering in
                withAnimation(TaskatyMetrics.easeHover) {
                    hoveredItem = hovering ? .dashboard : (hoveredItem == .dashboard ? nil : hoveredItem)
                }
            }
            .accessibilityLabel("Dashboard")

            TaskatyEdgeLightEmitter(
                edge: outerEdge,
                isActive: isActive,
                isHovered: isHovered,
                height: 24,
                bloomWidth: 36
            )
        }
        .frame(height: 44)
    }

    // MARK: - 3. Connections Row

    private var connectionsRow: some View {
        let isActive = selectedRoute == .connections
        let isHovered = hoveredItem == .connections

        return ZStack(alignment: outerEdge == .trailing ? .trailing : .leading) {
            Button {
                withAnimation(TaskatyMetrics.easeHover) {
                    selectedRoute = .connections
                }
            } label: {
                HStack(spacing: 10) {
                    BacklitIconBadge(
                        systemName: "point.3.connected.trianglepath.dotted",
                        size: 26,
                        isActive: isActive || isHovered,
                        emitterAlignment: outerEdge == .trailing
                            ? UnitPoint(x: 0.72, y: 0.28)
                            : UnitPoint(x: 0.28, y: 0.28)
                    )

                    Text("Connections")
                        .font(TaskatyTypography.sidebarItem)
                        .foregroundStyle(isActive || isHovered ? palette.textPrimary : palette.textSecondary)

                    Spacer(minLength: 4)

                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(isActive || isHovered ? palette.textSecondary : palette.textMuted)
                }
                .padding(.horizontal, 18)
                .frame(height: 42)
                .background {
                    TaskatyNavLightRowBackground(
                        isActive: isActive,
                        isHovered: isHovered,
                        lightEdge: outerEdge,
                        isNewTask: false
                    )
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hovering in
                withAnimation(TaskatyMetrics.easeHover) {
                    hoveredItem = hovering ? .connections : (hoveredItem == .connections ? nil : hoveredItem)
                }
            }
            .accessibilityLabel("Connections")

            TaskatyEdgeLightEmitter(
                edge: outerEdge,
                isActive: isActive,
                isHovered: isHovered,
                height: 24,
                bloomWidth: 36
            )
        }
        .frame(height: 44)
    }

    // MARK: - 3. Profile Row (Very Bottom — Displays Circular Avatar, Navigates Only)

    private var profileRow: some View {
        let isActive = selectedRoute == .profile
        let isHovered = hoveredItem == .profile
        let displayName = store.settings.userDisplayName.trimmingCharacters(in: .whitespacesAndNewlines)
        let captionText = displayName.isEmpty ? "Settings & preferences" : displayName

        return ZStack(alignment: outerEdge == .trailing ? .trailing : .leading) {
            Button {
                withAnimation(TaskatyMetrics.easeHover) {
                    selectedRoute = .profile
                }
            } label: {
                HStack(spacing: 10) {
                    ProfileAvatarView(
                        store: store,
                        size: 28,
                        isActive: isActive || isHovered,
                        emitterAlignment: outerEdge == .trailing
                            ? UnitPoint(x: 0.72, y: 0.28)
                            : UnitPoint(x: 0.28, y: 0.28)
                    )

                    VStack(alignment: .leading, spacing: 1) {
                        Text("Profile")
                            .font(TaskatyTypography.sidebarItem)
                            .foregroundStyle(isActive || isHovered ? palette.textPrimary : palette.textSecondary)

                        Text(captionText)
                            .font(TaskatyTypography.caption)
                            .foregroundStyle(palette.textTertiary)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 4)

                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(isActive || isHovered ? palette.textSecondary : palette.textMuted)
                }
                .padding(.horizontal, 18)
                .frame(height: 46)
                .background {
                    TaskatyNavLightRowBackground(
                        isActive: isActive,
                        isHovered: isHovered,
                        lightEdge: outerEdge,
                        isNewTask: false
                    )
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hovering in
                withAnimation(TaskatyMetrics.easeHover) {
                    hoveredItem = hovering ? .profile : (hoveredItem == .profile ? nil : hoveredItem)
                }
            }
            .accessibilityLabel("Profile and Settings")

            TaskatyEdgeLightEmitter(
                edge: outerEdge,
                isActive: isActive,
                isHovered: isHovered,
                height: 26,
                bloomWidth: 36
            )
        }
        .frame(height: 48)
    }
}
