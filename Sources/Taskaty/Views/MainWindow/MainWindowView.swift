import Observation
import SwiftUI
import TaskatyCore

// MARK: - Main Window Event Bridge

/// Lightweight observable bridge allowing `MainWindowController` to deliver `⌘N` / focus
/// triggers without ever replacing `NSHostingView.rootView` (preserving all SwiftUI state & sheets).
@MainActor
@Observable
public final class MainWindowBridge {
    public var newTaskTrigger: Int = 0

    public init() {}
}

// MARK: - Main Window Navigation Route

public enum MainWindowRoute: String, Equatable, Sendable {
    case today
    case dashboard
    case connections
    case profile
    case settings
}

// MARK: - Main Window Root View

/// Primary two-pane macOS desktop window for Taskaty.
/// Respects `store.settings.sidebarPosition` (`.left` by default), injects `TaskatyPalette`
/// and `AppLanguage` (English default, Arabic RTL supported), and connects global `⌘N` /
/// `newTaskTrigger` directly to the inline task composer.
public struct MainWindowView: View {
    @Bindable private var store: TaskStore
    private let bridge: MainWindowBridge?
    private let newTaskTrigger: Int
    private let onPreviewDynamicIsland: (() -> Void)?

    @ViewState private var selectedRoute: MainWindowRoute = .today
    @ViewState private var pendingFocusComposer: Bool = false
    @ViewState private var isNewTaskHighlighted: Bool = false

    public init(
        store: TaskStore,
        bridge: MainWindowBridge? = nil,
        newTaskTrigger: Int = 0,
        onPreviewDynamicIsland: (() -> Void)? = nil
    ) {
        self.store = store
        self.bridge = bridge
        self.newTaskTrigger = newTaskTrigger
        self.onPreviewDynamicIsland = onPreviewDynamicIsland
    }

    private var effectiveNewTaskTrigger: Int {
        bridge?.newTaskTrigger ?? newTaskTrigger
    }

    private var palette: TaskatyPalette {
        TaskatyPalette.resolve(from: store.settings)
    }

    public var body: some View {
        let currentPalette = palette
        let sidebarOnRight = store.settings.sidebarPosition == .right

        // Outer split remains physically LTR so `sidebarPosition == .left` ALWAYS docks the
        // main menu on the physical left edge beneath macOS traffic lights (even in Arabic RTL).
        HStack(spacing: 0) {
            if sidebarOnRight {
                mainCanvas(palette: currentPalette)
                    .taskatyLanguage(store.settings.language)
                hairlineDivider(palette: currentPalette)
                sidebar(edge: .trailing, palette: currentPalette)
                    .taskatyLanguage(store.settings.language)
            } else {
                sidebar(edge: .leading, palette: currentPalette)
                    .taskatyLanguage(store.settings.language)
                hairlineDivider(palette: currentPalette)
                mainCanvas(palette: currentPalette)
                    .taskatyLanguage(store.settings.language)
            }
        }
        .environment(\.layoutDirection, .leftToRight)
        .frame(minWidth: 780, idealWidth: 960, minHeight: 540, idealHeight: 660)
        .background(currentPalette.canvas.ignoresSafeArea())
        .taskatyPalette(currentPalette)
        .preferredColorScheme(currentPalette.colorScheme)
        .onChange(of: effectiveNewTaskTrigger) { _, _ in
            activateNewTaskComposer()
        }
        .animation(TaskatyMetrics.springSnappy, value: store.settings.sidebarPosition)
        .animation(TaskatyMetrics.easeHover, value: selectedRoute)
    }

    // MARK: - Subviews

    @ViewBuilder
    private func mainCanvas(palette: TaskatyPalette) -> some View {
        Group {
            switch selectedRoute {
            case .today:
                TodayTasksView(
                    store: store,
                    pendingFocusComposer: $pendingFocusComposer,
                    onComposerFocusChanged: { focused in
                        withAnimation(TaskatyMetrics.springSnappy) {
                            isNewTaskHighlighted = focused
                        }
                    },
                    onOpenProfile: {
                        withAnimation(TaskatyMetrics.easeHover) {
                            selectedRoute = .profile
                        }
                    }
                )
            case .dashboard:
                DashboardView(store: store)
            case .connections:
                ConnectionsView(store: store)
            case .profile:
                ProfileDetailsView(
                    store: store,
                    onOpenSettings: {
                        withAnimation(TaskatyMetrics.easeHover) {
                            selectedRoute = .settings
                        }
                    }
                )
            case .settings:
                ProfileSettingsView(
                    store: store,
                    onPreviewDynamicIsland: onPreviewDynamicIsland
                )
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(palette.canvas)
    }

    private func sidebar(edge: HorizontalEdge, palette: TaskatyPalette) -> some View {
        RightSidebarView(
            store: store,
            selectedRoute: $selectedRoute,
            outerEdge: edge,
            isNewTaskHighlighted: isNewTaskHighlighted,
            onBrandTap: {
                withAnimation(TaskatyMetrics.easeHover) {
                    selectedRoute = .today
                }
            },
            onNewTaskTap: {
                activateNewTaskComposer()
            }
        )
        .frame(width: 228)
        .frame(maxHeight: .infinity)
        .background(palette.sidebar)
    }

    private func hairlineDivider(palette: TaskatyPalette) -> some View {
        Rectangle()
            .fill(palette.hairline)
            .frame(width: 1)
            .ignoresSafeArea()
    }

    // MARK: - Actions

    private func activateNewTaskComposer() {
        selectedRoute = .today
        pendingFocusComposer = true
        withAnimation(TaskatyMetrics.springSnappy) {
            isNewTaskHighlighted = true
        }
    }
}
