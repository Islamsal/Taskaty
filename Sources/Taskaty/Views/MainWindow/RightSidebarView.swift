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
    @Environment(\.taskatyLanguage) private var language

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
        case settings
    }

    private var l10n: TaskatyL10n { TaskatyL10n(language) }

    /// Structural outer edge matches physical window edge (`.leading` = left, `.trailing` = right).
    private var emitterAlignment: Alignment {
        outerEdge == .trailing ? .trailing : .leading
    }

    private var emitterEdge: HorizontalEdge {
        outerEdge
    }

    private var headerHeight: CGFloat {
        56
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            brandHeader
                .padding(.top, outerEdge == .leading ? 22 : 0)
                .frame(height: outerEdge == .leading ? 78 : headerHeight, alignment: .center)

            Rectangle()
                .fill(palette.hairline)
                .frame(height: 1)

            // Main Menu — New task, Dashboard, Connections
            VStack(alignment: .leading, spacing: 6) {
                Text(l10n.mainMenu)
                    .taskatySectionLabel(palette: palette)
                    .padding(.horizontal, 18)
                    .padding(.top, 16)
                    .padding(.bottom, 4)

                newTaskRow
                dashboardRow
                connectionsRow
            }

            Spacer(minLength: 16)

            // Settings pinned cleanly to the very bottom (Profile lives behind the top-center avatar)
            Rectangle()
                .fill(palette.hairline)
                .frame(height: 1)

            settingsRow
                .padding(.vertical, 12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(palette.sidebar)
    }

    // MARK: - Brand Header (Lowered to Match Menu Option Size)

    private var brandHeader: some View {
        Button(action: onBrandTap) {
            HStack(spacing: 10) {
                TaskatyBrandIcon(size: 24, config: store.settings.appIcon)

                Text("Taskaty")
                    .font(TaskatyTypography.sidebarItem)
                    .foregroundStyle(palette.textPrimary)

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 6)
            .background {
                RoundedRectangle(cornerRadius: TaskatyMetrics.radiusRow, style: .continuous)
                    .fill(hoveredItem == .brand ? palette.interactive.opacity(0.45) : Color.clear)
                    .padding(.horizontal, 10)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(TaskatyMetrics.easeHover) {
                hoveredItem = hovering ? .brand : (hoveredItem == .brand ? nil : hoveredItem)
            }
        }
        .accessibilityLabel("Taskaty — \(l10n.tasksForToday)")
    }

    // MARK: - 1. New Task Row (Original Frameless White-Light Wash + Edge Pearl Emitter)

    private var newTaskRow: some View {
        let isActive = selectedRoute == .today
        let isHovered = hoveredItem == .newTask
        let visuallyActive = isActive || isNewTaskHighlighted

        return ZStack(alignment: emitterAlignment) {
            Button(action: onNewTaskTap) {
                HStack(spacing: 10) {
                    BacklitIconBadge(
                        systemName: "plus",
                        size: 26,
                        isActive: visuallyActive || isHovered,
                        emitterAlignment: emitterEdge == .trailing
                            ? UnitPoint(x: 0.72, y: 0.22)
                            : UnitPoint(x: 0.28, y: 0.22)
                    )

                    Text(l10n.newTask)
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
                        lightEdge: emitterEdge,
                        isNewTask: true
                    )
                    .environment(\.layoutDirection, .leftToRight)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .environment(\.layoutDirection, language.isRTL ? .rightToLeft : .leftToRight)
            .onHover { hovering in
                withAnimation(TaskatyMetrics.easeHover) {
                    hoveredItem = hovering ? .newTask : (hoveredItem == .newTask ? nil : hoveredItem)
                }
            }
            .accessibilityLabel("\(l10n.newTask) (Command N)")

            TaskatyEdgeLightEmitter(
                edge: emitterEdge,
                isActive: visuallyActive,
                isHovered: isHovered,
                height: 26,
                bloomWidth: 38
            )
            .environment(\.layoutDirection, .leftToRight)
        }
        .environment(\.layoutDirection, .leftToRight)
        .frame(height: 44)
    }

    // MARK: - 2. Dashboard Row (Cadence Grid Icon)

    private var dashboardRow: some View {
        let isActive = selectedRoute == .dashboard
        let isHovered = hoveredItem == .dashboard

        return ZStack(alignment: emitterAlignment) {
            Button {
                withAnimation(TaskatyMetrics.easeHover) {
                    selectedRoute = .dashboard
                }
            } label: {
                HStack(spacing: 10) {
                    DashboardBacklitIconBadge(
                        size: 26,
                        isActive: isActive || isHovered,
                        emitterAlignment: emitterEdge == .trailing
                            ? UnitPoint(x: 0.72, y: 0.28)
                            : UnitPoint(x: 0.28, y: 0.28)
                    )

                    Text(l10n.dashboard)
                        .font(TaskatyTypography.sidebarItem)
                        .foregroundStyle(isActive || isHovered ? palette.textPrimary : palette.textSecondary)

                    Spacer(minLength: 4)

                    Image(systemName: "chevron.forward")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(isActive || isHovered ? palette.textSecondary : palette.textMuted)
                }
                .padding(.horizontal, 18)
                .frame(height: 42)
                .background {
                    TaskatyNavLightRowBackground(
                        isActive: isActive,
                        isHovered: isHovered,
                        lightEdge: emitterEdge,
                        isNewTask: false
                    )
                    .environment(\.layoutDirection, .leftToRight)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .environment(\.layoutDirection, language.isRTL ? .rightToLeft : .leftToRight)
            .onHover { hovering in
                withAnimation(TaskatyMetrics.easeHover) {
                    hoveredItem = hovering ? .dashboard : (hoveredItem == .dashboard ? nil : hoveredItem)
                }
            }
            .accessibilityLabel(l10n.dashboard)

            TaskatyEdgeLightEmitter(
                edge: emitterEdge,
                isActive: isActive,
                isHovered: isHovered,
                height: 24,
                bloomWidth: 36
            )
            .environment(\.layoutDirection, .leftToRight)
        }
        .environment(\.layoutDirection, .leftToRight)
        .frame(height: 44)
    }

    // MARK: - 3. Connections Row

    private var connectionsRow: some View {
        let isActive = selectedRoute == .connections
        let isHovered = hoveredItem == .connections

        return ZStack(alignment: emitterAlignment) {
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
                        emitterAlignment: emitterEdge == .trailing
                            ? UnitPoint(x: 0.72, y: 0.28)
                            : UnitPoint(x: 0.28, y: 0.28)
                    )

                    Text(l10n.connections)
                        .font(TaskatyTypography.sidebarItem)
                        .foregroundStyle(isActive || isHovered ? palette.textPrimary : palette.textSecondary)

                    Spacer(minLength: 4)

                    Image(systemName: "chevron.forward")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(isActive || isHovered ? palette.textSecondary : palette.textMuted)
                }
                .padding(.horizontal, 18)
                .frame(height: 42)
                .background {
                    TaskatyNavLightRowBackground(
                        isActive: isActive,
                        isHovered: isHovered,
                        lightEdge: emitterEdge,
                        isNewTask: false
                    )
                    .environment(\.layoutDirection, .leftToRight)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .environment(\.layoutDirection, language.isRTL ? .rightToLeft : .leftToRight)
            .onHover { hovering in
                withAnimation(TaskatyMetrics.easeHover) {
                    hoveredItem = hovering ? .connections : (hoveredItem == .connections ? nil : hoveredItem)
                }
            }
            .accessibilityLabel(l10n.connections)

            TaskatyEdgeLightEmitter(
                edge: emitterEdge,
                isActive: isActive,
                isHovered: isHovered,
                height: 24,
                bloomWidth: 36
            )
            .environment(\.layoutDirection, .leftToRight)
        }
        .environment(\.layoutDirection, .leftToRight)
        .frame(height: 44)
    }

    // MARK: - 4. Settings Row (Very Bottom — Gear Icon Replaces Profile)

    private var settingsRow: some View {
        let isActive = selectedRoute == .settings
        let isHovered = hoveredItem == .settings

        return ZStack(alignment: emitterAlignment) {
            Button {
                withAnimation(TaskatyMetrics.easeHover) {
                    selectedRoute = .settings
                }
            } label: {
                HStack(spacing: 10) {
                    BacklitIconBadge(
                        systemName: "gearshape",
                        size: 26,
                        isActive: isActive || isHovered,
                        emitterAlignment: emitterEdge == .trailing
                            ? UnitPoint(x: 0.72, y: 0.28)
                            : UnitPoint(x: 0.28, y: 0.28)
                    )

                    Text(l10n.settings)
                        .font(TaskatyTypography.sidebarItem)
                        .foregroundStyle(isActive || isHovered ? palette.textPrimary : palette.textSecondary)

                    Spacer(minLength: 4)

                    Image(systemName: "chevron.forward")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(isActive || isHovered ? palette.textSecondary : palette.textMuted)
                }
                .padding(.horizontal, 18)
                .frame(height: 42)
                .background {
                    TaskatyNavLightRowBackground(
                        isActive: isActive,
                        isHovered: isHovered,
                        lightEdge: emitterEdge,
                        isNewTask: false
                    )
                    .environment(\.layoutDirection, .leftToRight)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .environment(\.layoutDirection, language.isRTL ? .rightToLeft : .leftToRight)
            .onHover { hovering in
                withAnimation(TaskatyMetrics.easeHover) {
                    hoveredItem = hovering ? .settings : (hoveredItem == .settings ? nil : hoveredItem)
                }
            }
            .accessibilityLabel(l10n.settings)

            TaskatyEdgeLightEmitter(
                edge: emitterEdge,
                isActive: isActive,
                isHovered: isHovered,
                height: 24,
                bloomWidth: 36
            )
            .environment(\.layoutDirection, .leftToRight)
        }
        .environment(\.layoutDirection, .leftToRight)
        .frame(height: 44)
    }
}
