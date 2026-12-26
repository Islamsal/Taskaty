import AppKit
import SwiftUI
import TaskatyCore

/// Renders deterministic 2x Retina PNG snapshots of all key Taskaty UI states
/// when invoked with `--render-snapshots <output-dir>`.
@MainActor
enum SnapshotRenderer {
    static func renderAll(to directoryPath: String) throws {
        let outputDir = URL(fileURLWithPath: directoryPath, isDirectory: true)
        try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)

        let m5Geometry = NotchGeometry.compute(
            screenFrame: NSRect(x: 0, y: 0, width: 1512, height: 993),
            safeAreaTop: 40,
            auxiliaryTopLeft: NSRect(x: 0, y: 953, width: 726.5, height: 40),
            auxiliaryTopRight: NSRect(x: 785.5, y: 953, width: 726.5, height: 40)
        )

        let nonNotchGeometry = NotchGeometry.compute(
            screenFrame: NSRect(x: 0, y: 0, width: 1440, height: 900),
            safeAreaTop: 0,
            auxiliaryTopLeft: nil,
            auxiliaryTopRight: nil
        )

        // 1. Dynamic Island — Dark (Default), Floating Box over simulated desktop wallpaper + M5 Pro camera pill
        do {
            let store = makeDemoStore(theme: .dark, accent: .white, includePreMidnight: false)
            let cardHeight = DynamicIslandCardView.estimatedCardHeight(for: store, showsQuickAdd: false)
            let frame = m5Geometry.expandedFrame(cardHeight: cardHeight + 16)
            let view = ZStack(alignment: .top) {
                // Simulated macOS desktop wallpaper (soft dark slate & sapphire bloom)
                LinearGradient(
                    colors: [Color(hex: 0x222938), Color(hex: 0x161B26), Color(hex: 0x12151E)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                // Mock physical M5 Pro top-bar strip & hardware camera pill (for visual context only)
                VStack(spacing: 0) {
                    ZStack {
                        Color.white.opacity(0.06)
                            .frame(height: m5Geometry.safeAreaTop)
                        Capsule(style: .continuous)
                            .fill(Color.black)
                            .frame(width: m5Geometry.cutoutRect.width, height: 26)
                    }
                    Spacer()
                }
                DynamicIslandCardView(
                    store: store,
                    geometry: m5Geometry,
                    isExpanded: true,
                    showsQuickAdd: false,
                    forceExpandForSnapshot: true
                )
                .frame(width: frame.width, height: frame.height)
            }
            .frame(width: frame.width + 64, height: frame.height + 18)
            try renderPNG(view, to: outputDir.appendingPathComponent("island_dark_expanded.png"))
        }

        // 2. Dynamic Island — Light (Warm Ivory Floating Box over light macOS wallpaper)
        do {
            let store = makeDemoStore(theme: .light, accent: .white, includePreMidnight: false)
            let cardHeight = DynamicIslandCardView.estimatedCardHeight(for: store, showsQuickAdd: false)
            let frame = m5Geometry.expandedFrame(cardHeight: cardHeight + 16)
            let view = ZStack(alignment: .top) {
                LinearGradient(
                    colors: [Color(hex: 0xDCE3EC), Color(hex: 0xECE8E1), Color(hex: 0xD7D2C9)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                VStack(spacing: 0) {
                    ZStack {
                        Color.white.opacity(0.35)
                            .frame(height: m5Geometry.safeAreaTop)
                        Capsule(style: .continuous)
                            .fill(Color.black)
                            .frame(width: m5Geometry.cutoutRect.width, height: 26)
                    }
                    Spacer()
                }
                DynamicIslandCardView(
                    store: store,
                    geometry: m5Geometry,
                    isExpanded: true,
                    showsQuickAdd: false,
                    forceExpandForSnapshot: true
                )
                .frame(width: frame.width, height: frame.height)
            }
            .frame(width: frame.width + 64, height: frame.height + 18)
            try renderPNG(view, to: outputDir.appendingPathComponent("island_light_expanded.png"))
        }

        // 3. Dynamic Island — Pre-Midnight 3h Prompt + Quick-Add Open (Dark + Ice Blue Floating Box)
        do {
            let store = makeDemoStore(theme: .dark, accent: .iceBlue, includePreMidnight: true)
            let cardHeight = DynamicIslandCardView.estimatedCardHeight(for: store, showsQuickAdd: true)
            let frame = m5Geometry.expandedFrame(cardHeight: cardHeight + 16)
            let view = ZStack(alignment: .top) {
                LinearGradient(
                    colors: [Color(hex: 0x1D2534), Color(hex: 0x141822)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                VStack(spacing: 0) {
                    ZStack {
                        Color.white.opacity(0.05)
                            .frame(height: m5Geometry.safeAreaTop)
                        Capsule(style: .continuous)
                            .fill(Color.black)
                            .frame(width: m5Geometry.cutoutRect.width, height: 26)
                    }
                    Spacer()
                }
                DynamicIslandCardView(
                    store: store,
                    geometry: m5Geometry,
                    isExpanded: true,
                    showsQuickAdd: true,
                    initialQuickAddText: "Review tomorrow's launch checklist",
                    forceExpandForSnapshot: true
                )
                .frame(width: frame.width, height: frame.height)
            }
            .frame(width: frame.width + 64, height: frame.height + 18)
            try renderHostedPNG(
                view,
                size: NSSize(width: frame.width + 64, height: frame.height + 18),
                appearance: .darkAqua,
                to: outputDir.appendingPathComponent("island_premidnight_iceblue.png")
            )
        }

        // 4. Dynamic Island — Collapsed Whisper-Subtle Trigger Over M5 Pro Camera Pill
        do {
            let store = makeDemoStore(theme: .dark, accent: .white, includePreMidnight: false)
            let collapsed = m5Geometry.collapsedFrame
            let view = ZStack(alignment: .top) {
                VStack(spacing: 0) {
                    LinearGradient(
                        colors: [Color(hex: 0xD8DCE3), Color(hex: 0xCBD1DA)],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                    .frame(height: 40)
                    LinearGradient(
                        colors: [Color(hex: 0x20242C), Color(hex: 0x14171D)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                }
                // Simulated physical M5 Pro camera pill
                Capsule(style: .continuous)
                    .fill(Color.black)
                    .frame(width: m5Geometry.cutoutRect.width, height: 26)
                    .padding(.top, 7)

                DynamicIslandCardView(
                    store: store,
                    geometry: m5Geometry,
                    isExpanded: false,
                    isHoveringCollapsed: false,
                    showsQuickAdd: false
                )
                .frame(width: collapsed.width, height: collapsed.height)
            }
            .frame(width: 320, height: 96)
            try renderPNG(view, to: outputDir.appendingPathComponent("island_dark_collapsed.png"))
        }

        // 5. Dynamic Island — Non-Notch Display Floating Box
        do {
            let store = makeDemoStore(theme: .dark, accent: .white, includePreMidnight: false)
            let cardHeight = DynamicIslandCardView.estimatedCardHeight(for: store, showsQuickAdd: false)
            let frame = nonNotchGeometry.expandedFrame(cardHeight: cardHeight + 16)
            let view = ZStack(alignment: .top) {
                LinearGradient(
                    colors: [Color(hex: 0x232936), Color(hex: 0x161922)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                DynamicIslandCardView(
                    store: store,
                    geometry: nonNotchGeometry,
                    isExpanded: true,
                    showsQuickAdd: false,
                    forceExpandForSnapshot: true
                )
                .frame(width: frame.width, height: frame.height)
            }
            .frame(width: frame.width + 64, height: frame.height + 18)
            try renderPNG(view, to: outputDir.appendingPathComponent("island_nonnotch_expanded.png"))
        }

        // 6. Main Window — Dark Theme (White Light Default)
        do {
            let store = makeDemoStore(theme: .dark, accent: .white, includePreMidnight: false)
            let view = MainWindowView(store: store)
                .frame(width: 960, height: 660)
            try renderHostedPNG(view, size: NSSize(width: 960, height: 660), appearance: .darkAqua, to: outputDir.appendingPathComponent("main_window_dark.png"))
        }

        // 7. Main Window — Dark Theme (Ice Blue Accent + Pre-Midnight Banner)
        do {
            let store = makeDemoStore(theme: .dark, accent: .iceBlue, includePreMidnight: true)
            let view = MainWindowView(store: store)
                .frame(width: 960, height: 660)
            try renderHostedPNG(view, size: NSSize(width: 960, height: 660), appearance: .darkAqua, to: outputDir.appendingPathComponent("main_window_iceblue_premidnight.png"))
        }

        // 8. Main Window — Light Theme (Warm Ivory)
        do {
            let store = makeDemoStore(theme: .light, accent: .white, includePreMidnight: false)
            let view = MainWindowView(store: store)
                .frame(width: 960, height: 660)
            try renderHostedPNG(view, size: NSSize(width: 960, height: 660), appearance: .aqua, to: outputDir.appendingPathComponent("main_window_light.png"))
        }

        // 9. Connections — Dark Theme
        do {
            let store = makeDemoStore(theme: .dark, accent: .white, includePreMidnight: false)
            let palette = TaskatyPalette.resolve(from: store.settings)
            let view = ConnectionsView(store: store)
                .frame(width: 732, height: 660)
                .background(palette.canvas)
                .taskatyPalette(palette)
                .environment(\.colorScheme, palette.colorScheme)
            try renderHostedPNG(view, size: NSSize(width: 732, height: 660), appearance: .darkAqua, to: outputDir.appendingPathComponent("connections_dark.png"))
        }

        // 10. Profile & Settings — Dark Theme
        do {
            let store = makeDemoStore(theme: .dark, accent: .white, includePreMidnight: false)
            let palette = TaskatyPalette.resolve(from: store.settings)
            let view = ProfileSettingsView(store: store, onPreviewDynamicIsland: {})
                .frame(width: 732, height: 820)
                .background(palette.canvas)
                .taskatyPalette(palette)
                .environment(\.colorScheme, palette.colorScheme)
            try renderHostedPNG(view, size: NSSize(width: 732, height: 820), appearance: .darkAqua, to: outputDir.appendingPathComponent("profile_settings_dark.png"))
        }

        // 11. Task Customization Popover — Dark Theme
        do {
            let store = makeDemoStore(theme: .dark, accent: .white, includePreMidnight: false)
            let palette = TaskatyPalette.resolve(from: store.settings)
            if let task = store.activeTasks.first {
                let view = ZStack {
                    palette.canvas
                    TaskCustomizationPopover(task: task, store: store, onRequestAddStep: {}, onDismiss: {})
                        .padding(20)
                }
                .frame(width: 340, height: 460)
                .taskatyPalette(palette)
                .environment(\.colorScheme, palette.colorScheme)
                try renderHostedPNG(view, size: NSSize(width: 340, height: 460), appearance: .darkAqua, to: outputDir.appendingPathComponent("task_popover_dark.png"))
            }
        }

        // 12. Progression Card Expanded — Dark Theme
        do {
            let store = makeDemoStore(theme: .dark, accent: .white, includePreMidnight: false)
            let palette = TaskatyPalette.resolve(from: store.settings)
            if let progression = store.activeProgressionTask {
                let view = ZStack {
                    palette.canvas
                    ProgressionCardView(task: progression, store: store, startsExpanded: true)
                        .padding(24)
                }
                .frame(width: 680, height: 430)
                .taskatyPalette(palette)
                .environment(\.colorScheme, palette.colorScheme)
                try renderHostedPNG(view, size: NSSize(width: 680, height: 430), appearance: .darkAqua, to: outputDir.appendingPathComponent("progression_expanded_dark.png"))
            }
        }

        // 13. Main Window — First Launch (0 Tasks, Dark — Prototype #1 Obsidian Zen Anchor)
        do {
            let store = makeEmptyStore(theme: .dark, accent: .white)
            let view = MainWindowView(store: store)
                .frame(width: 960, height: 660)
            try renderHostedPNG(view, size: NSSize(width: 960, height: 660), appearance: .darkAqua, to: outputDir.appendingPathComponent("main_window_first_launch_dark.png"))
        }

        // 14. Main Window — First Launch (0 Tasks, Warm Ivory Light Theme)
        do {
            let store = makeEmptyStore(theme: .light, accent: .white)
            let view = MainWindowView(store: store)
                .frame(width: 960, height: 660)
            try renderHostedPNG(view, size: NSSize(width: 960, height: 660), appearance: .aqua, to: outputDir.appendingPathComponent("main_window_first_launch_light.png"))
        }

        // 15. App Icon Picker Expanded — Dark Theme (visual Dock stage, 5 icons, 6 themes, zero "Preview")
        do {
            let store = makeDemoStore(theme: .dark, accent: .white, includePreMidnight: false)
            let palette = TaskatyPalette.resolve(from: store.settings)
            let view = ZStack(alignment: .top) {
                palette.canvas
                VStack(alignment: .leading, spacing: 14) {
                    Text("Appearance & Layout")
                        .taskatySectionLabel(palette: palette)
                        .padding(.horizontal, 4)

                    AppIconPickerSection(store: store, initiallyExpanded: true)
                        .smokedGlassSurface(cornerRadius: TaskatyMetrics.radiusCard, palette: palette)
                }
                .padding(24)
            }
            .frame(width: 720, height: 600)
            .taskatyPalette(palette)
            .environment(\.colorScheme, palette.colorScheme)
            try renderHostedPNG(view, size: NSSize(width: 720, height: 600), appearance: .darkAqua, to: outputDir.appendingPathComponent("profile_icon_picker_expanded_dark.png"))
        }

        // 16. Predictive Ghost-Text Composer + Crisp Outward-Glow Icon Badges (Dark)
        do {
            let store = makeDemoStore(theme: .dark, accent: .white, includePreMidnight: false)
            store.addTask(title: "Review pull requests", period: .thisDay)
            let palette = TaskatyPalette.resolve(from: store.settings)
            let prediction = store.predictTaskTitle(for: "Rev")
            let cardHeight = DynamicIslandCardView.estimatedCardHeight(for: store, showsQuickAdd: true)
            let frame = m5Geometry.expandedFrame(cardHeight: cardHeight + 16)
            let view = ZStack(alignment: .top) {
                LinearGradient(
                    colors: [Color(hex: 0x1D2534), Color(hex: 0x141822)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                VStack(spacing: 18) {
                    // Crisp outward-glow icon badges row (verifying zero center washout)
                    HStack(spacing: 18) {
                        HStack(spacing: 10) {
                            BacklitIconBadge(systemName: "plus", size: 28, isActive: true, palette: palette)
                            Text("New task")
                                .font(TaskatyTypography.sidebarItem)
                                .foregroundStyle(palette.textPrimary)
                        }
                        HStack(spacing: 10) {
                            BacklitIconBadge(systemName: "point.3.connected.trianglepath.dotted", size: 28, isActive: true, palette: palette)
                            Text("Connections")
                                .font(TaskatyTypography.sidebarItem)
                                .foregroundStyle(palette.textPrimary)
                        }
                        HStack(spacing: 10) {
                            BacklitIconBadge(systemName: "person", size: 28, isActive: false, palette: palette)
                            Text("Profile")
                                .font(TaskatyTypography.sidebarItem)
                                .foregroundStyle(palette.textSecondary)
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
                    .smokedGlassSurface(cornerRadius: 12, palette: palette)

                    // Predictive ghost-text composer preview showing typed prefix + shadow suffix + Tab badge
                    HStack(spacing: 10) {
                        Image(systemName: "plus")
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(palette.textSecondary)

                        PredictiveTaskTextField(
                            text: .constant("Rev"),
                            placeholder: "Add a task for today...",
                            prediction: prediction,
                            font: NSFont.systemFont(ofSize: 13.5, weight: .regular),
                            textColor: NSColor(srgbRed: 0.96, green: 0.96, blue: 0.97, alpha: 1.0),
                            placeholderColor: NSColor(srgbRed: 0.55, green: 0.55, blue: 0.58, alpha: 0.85),
                            ghostColor: NSColor(srgbRed: 0.96, green: 0.96, blue: 0.97, alpha: 0.34),
                            onSubmit: {}
                        )
                        .frame(height: 22)

                        if prediction != nil {
                            KeycapBadge("Tab", palette: palette)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .background {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(palette.card)
                            .overlay {
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(palette.hairlineStrong, lineWidth: 1)
                            }
                    }
                    .frame(width: 520)

                    // Also verify Dynamic Island quick-add with predictive ghost completion
                    DynamicIslandCardView(
                        store: store,
                        geometry: nonNotchGeometry,
                        isExpanded: true,
                        showsQuickAdd: true,
                        initialQuickAddText: "Rev",
                        forceExpandForSnapshot: true
                    )
                    .frame(width: frame.width, height: frame.height - 28)
                }
                .padding(.top, 28)
            }
            .frame(width: 680, height: 640)
            .taskatyPalette(palette)
            .environment(\.colorScheme, palette.colorScheme)
            try renderHostedPNG(view, size: NSSize(width: 680, height: 640), appearance: .darkAqua, to: outputDir.appendingPathComponent("main_window_predictive_dark.png"))
        }

        // 17. Dashboard — Dark Theme (White Light, demo 220-day history, settled ring)
        do {
            let store = makeDemoStore(theme: .dark, accent: .white, includePreMidnight: false)
            let palette = TaskatyPalette.resolve(from: store.settings)
            let view = DashboardView(store: store, initiallySettled: true)
                .frame(width: 732, height: 680)
                .background(palette.canvas)
                .taskatyPalette(palette)
                .environment(\.colorScheme, palette.colorScheme)
            try renderHostedPNG(view, size: NSSize(width: 732, height: 680), appearance: .darkAqua, to: outputDir.appendingPathComponent("dashboard_dark_week.png"))
        }

        // 18. Dashboard — Light Theme (Warm Ivory, demo 220-day history, settled ring)
        do {
            let store = makeDemoStore(theme: .light, accent: .white, includePreMidnight: false)
            let palette = TaskatyPalette.resolve(from: store.settings)
            let view = DashboardView(store: store, initiallySettled: true)
                .frame(width: 732, height: 680)
                .background(palette.canvas)
                .taskatyPalette(palette)
                .environment(\.colorScheme, palette.colorScheme)
            try renderHostedPNG(view, size: NSSize(width: 732, height: 680), appearance: .aqua, to: outputDir.appendingPathComponent("dashboard_light_month.png"))
        }

        // 19. Dashboard — Empty Fresh Launch (Dark Theme, 0 tasks, zero fake data)
        do {
            let store = makeEmptyStore(theme: .dark, accent: .white)
            let palette = TaskatyPalette.resolve(from: store.settings)
            let view = DashboardView(store: store, initiallySettled: true)
                .frame(width: 732, height: 680)
                .background(palette.canvas)
                .taskatyPalette(palette)
                .environment(\.colorScheme, palette.colorScheme)
            try renderHostedPNG(view, size: NSSize(width: 732, height: 680), appearance: .darkAqua, to: outputDir.appendingPathComponent("dashboard_empty_dark.png"))
        }

        // 20. Dynamic Island — Perimeter Ring Hover (Halved Rounded Outward-Only Glow, Un-glowing Head Circle)
        do {
            let store = makeDemoStore(theme: .dark, accent: .white, includePreMidnight: false)
            let cardHeight = DynamicIslandCardView.estimatedCardHeight(for: store, showsQuickAdd: false)
            let frame = m5Geometry.expandedFrame(cardHeight: cardHeight + 16)
            let view = ZStack(alignment: .top) {
                LinearGradient(
                    colors: [Color(hex: 0x1E2534), Color(hex: 0x121620)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                VStack(spacing: 0) {
                    ZStack {
                        Color.white.opacity(0.05).frame(height: m5Geometry.safeAreaTop)
                        Capsule(style: .continuous)
                            .fill(Color.black)
                            .frame(width: m5Geometry.cutoutRect.width, height: 26)
                    }
                    Spacer()
                }
                DynamicIslandCardView(
                    store: store,
                    geometry: m5Geometry,
                    isExpanded: true,
                    showsQuickAdd: false,
                    forceExpandForSnapshot: true,
                    forceRingHoverForSnapshot: true
                )
                .frame(width: frame.width, height: frame.height)
            }
            .frame(width: frame.width + 48, height: frame.height + 16)
            try renderPNG(view, to: outputDir.appendingPathComponent("island_ring_hover_dark.png"))
        }

        // 21. Dynamic Island — Single-Slot Cycle Lens (All Same Time — Pure Air, Zero Pagination)
        do {
            let store = makeEmptyStore(theme: .dark, accent: .white)
            store.addTask(title: "Finalize Q2 architecture review", period: .thisDay)
            store.addTask(title: "Ship Dynamic Island polish", period: .thisDay)
            let cardHeight = DynamicIslandCardView.estimatedCardHeight(for: store, showsQuickAdd: false) + 92
            let frame = m5Geometry.expandedFrame(cardHeight: cardHeight)
            let view = ZStack(alignment: .top) {
                LinearGradient(
                    colors: [Color(hex: 0x1E2534), Color(hex: 0x121620)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                DynamicIslandCardView(
                    store: store,
                    geometry: m5Geometry,
                    isExpanded: true,
                    showsQuickAdd: false,
                    initialShowsTimerLens: true,
                    forceExpandForSnapshot: true
                )
                .frame(width: frame.width, height: frame.height)
            }
            .frame(width: frame.width + 48, height: frame.height + 16)
            try renderPNG(view, to: outputDir.appendingPathComponent("island_timer_lens_same_dark.png"))
        }

        // 22. Dynamic Island — Single-Slot Cycle Lens (Mixed Timers — Whisper Dot Pager)
        do {
            let store = makeDemoStore(theme: .dark, accent: .iceBlue, includePreMidnight: false)
            store.addTask(title: "Deep work sprint", period: .customHours(6))
            let cardHeight = DynamicIslandCardView.estimatedCardHeight(for: store, showsQuickAdd: false)
            let frame = m5Geometry.expandedFrame(cardHeight: cardHeight + 16)
            let view = ZStack(alignment: .top) {
                LinearGradient(
                    colors: [Color(hex: 0x182130), Color(hex: 0x10151F)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                DynamicIslandCardView(
                    store: store,
                    geometry: m5Geometry,
                    isExpanded: true,
                    showsQuickAdd: false,
                    initialShowsTimerLens: true,
                    forceExpandForSnapshot: true
                )
                .frame(width: frame.width, height: frame.height)
            }
            .frame(width: frame.width + 48, height: frame.height + 16)
            try renderPNG(view, to: outputDir.appendingPathComponent("island_timer_lens_mixed_dark.png"))
        }

        // 23. Dynamic Island — Single-Slot Cycle Lens (Warm Ivory Light Theme)
        do {
            let store = makeEmptyStore(theme: .light, accent: .white)
            store.addTask(title: "Prepare keynote deck", period: .thisDay)
            store.addTask(title: "Review design notes", period: .thisDay)
            let cardHeight = DynamicIslandCardView.estimatedCardHeight(for: store, showsQuickAdd: false) + 92
            let frame = m5Geometry.expandedFrame(cardHeight: cardHeight)
            let view = ZStack(alignment: .top) {
                LinearGradient(
                    colors: [Color(hex: 0xDCE3EC), Color(hex: 0xECE8E1)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                DynamicIslandCardView(
                    store: store,
                    geometry: m5Geometry,
                    isExpanded: true,
                    showsQuickAdd: false,
                    initialShowsTimerLens: true,
                    forceExpandForSnapshot: true
                )
                .frame(width: frame.width, height: frame.height)
            }
            .frame(width: frame.width + 48, height: frame.height + 16)
            try renderPNG(view, to: outputDir.appendingPathComponent("island_timer_lens_light.png"))
        }

        // 24. v2 Main Window — Dark Theme, Left Sidebar Default, Dead-Center Frameless Avatar (30% arc)
        do {
            let store = makeDemoStore(theme: .dark, accent: .white, includePreMidnight: false)
            store.updateSettings {
                $0.sidebarPosition = .left
                $0.language = .english
                $0.userDisplayName = "Eso"
            }
            let palette = TaskatyPalette.resolve(from: store.settings)
            let view = HStack(spacing: 0) {
                RightSidebarView(
                    store: store,
                    selectedRoute: .constant(.today),
                    outerEdge: .leading,
                    isNewTaskHighlighted: false,
                    onBrandTap: {},
                    onNewTaskTap: {}
                )
                .frame(width: 228)
                .background(palette.sidebar)
                .taskatyLanguage(.english)

                Rectangle().fill(palette.hairline).frame(width: 1)

                TodayTasksView(
                    store: store,
                    forceAvatarOpenForSnapshot: true,
                    forceAvatarPlusHoverForSnapshot: false
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(palette.canvas)
                .taskatyLanguage(.english)
            }
            .environment(\.layoutDirection, .leftToRight)
            .frame(width: 960, height: 640)
            .taskatyPalette(palette)
            .environment(\.colorScheme, palette.colorScheme)
            try renderHostedPNG(view, size: NSSize(width: 960, height: 640), appearance: .darkAqua, to: outputDir.appendingPathComponent("verify_main_dark_left_30pct.png"))
        }

        // 25. v2 Main Window — Dark Theme, Left Sidebar, + Hovered (100% rim + beneath shadow)
        do {
            let store = makeDemoStore(theme: .dark, accent: .white, includePreMidnight: false)
            store.updateSettings {
                $0.sidebarPosition = .left
                $0.language = .english
                $0.userDisplayName = "Eso"
            }
            let palette = TaskatyPalette.resolve(from: store.settings)
            let view = HStack(spacing: 0) {
                RightSidebarView(
                    store: store,
                    selectedRoute: .constant(.today),
                    outerEdge: .leading,
                    isNewTaskHighlighted: false,
                    onBrandTap: {},
                    onNewTaskTap: {}
                )
                .frame(width: 228)
                .background(palette.sidebar)
                .taskatyLanguage(.english)

                Rectangle().fill(palette.hairline).frame(width: 1)

                TodayTasksView(
                    store: store,
                    forceAvatarOpenForSnapshot: true,
                    forceAvatarPlusHoverForSnapshot: true
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(palette.canvas)
                .taskatyLanguage(.english)
            }
            .environment(\.layoutDirection, .leftToRight)
            .frame(width: 960, height: 640)
            .taskatyPalette(palette)
            .environment(\.colorScheme, palette.colorScheme)
            try renderHostedPNG(view, size: NSSize(width: 960, height: 640), appearance: .darkAqua, to: outputDir.appendingPathComponent("verify_main_dark_left_100pct.png"))
        }

        // 26. v2 Settings — Light Theme ("Dark Light" label + English/العربية + Left default)
        do {
            let store = makeDemoStore(theme: .light, accent: .white, includePreMidnight: false)
            store.updateSettings {
                $0.sidebarPosition = .left
                $0.language = .english
            }
            let palette = TaskatyPalette.resolve(from: store.settings)
            let view = HStack(spacing: 0) {
                RightSidebarView(
                    store: store,
                    selectedRoute: .constant(.settings),
                    outerEdge: .leading,
                    isNewTaskHighlighted: false,
                    onBrandTap: {},
                    onNewTaskTap: {}
                )
                .frame(width: 228)
                .background(palette.sidebar)
                .taskatyLanguage(.english)

                Rectangle().fill(palette.hairline).frame(width: 1)

                ProfileSettingsView(store: store)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(palette.canvas)
                    .taskatyLanguage(.english)
            }
            .environment(\.layoutDirection, .leftToRight)
            .frame(width: 960, height: 680)
            .taskatyPalette(palette)
            .environment(\.colorScheme, palette.colorScheme)
            try renderHostedPNG(view, size: NSSize(width: 960, height: 680), appearance: .aqua, to: outputDir.appendingPathComponent("verify_settings_light_darklight.png"))
        }

        // 27. v2 Main Window — Arabic RTL, Left Sidebar Docked Physically Left, + on Right (30% arc)
        do {
            let store = makeDemoStore(theme: .dark, accent: .white, includePreMidnight: false)
            store.updateSettings {
                $0.sidebarPosition = .left
                $0.language = .arabic
                $0.userDisplayName = "Eso"
            }
            let palette = TaskatyPalette.resolve(from: store.settings)
            let view = HStack(spacing: 0) {
                RightSidebarView(
                    store: store,
                    selectedRoute: .constant(.today),
                    outerEdge: .leading,
                    isNewTaskHighlighted: false,
                    onBrandTap: {},
                    onNewTaskTap: {}
                )
                .frame(width: 228)
                .background(palette.sidebar)
                .taskatyLanguage(.arabic)

                Rectangle().fill(palette.hairline).frame(width: 1)

                TodayTasksView(
                    store: store,
                    forceAvatarOpenForSnapshot: true,
                    forceAvatarPlusHoverForSnapshot: false
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(palette.canvas)
                .taskatyLanguage(.arabic)
            }
            .environment(\.layoutDirection, .leftToRight)
            .frame(width: 960, height: 640)
            .taskatyPalette(palette)
            .environment(\.colorScheme, palette.colorScheme)
            try renderHostedPNG(view, size: NSSize(width: 960, height: 640), appearance: .darkAqua, to: outputDir.appendingPathComponent("verify_main_arabic_rtl_left.png"))
        }

        // 28. v2 Settings — Arabic RTL Light Mode ("إضاءة داكنة" + العربية)
        do {
            let store = makeDemoStore(theme: .light, accent: .white, includePreMidnight: false)
            store.updateSettings {
                $0.sidebarPosition = .left
                $0.language = .arabic
            }
            let palette = TaskatyPalette.resolve(from: store.settings)
            let view = HStack(spacing: 0) {
                RightSidebarView(
                    store: store,
                    selectedRoute: .constant(.settings),
                    outerEdge: .leading,
                    isNewTaskHighlighted: false,
                    onBrandTap: {},
                    onNewTaskTap: {}
                )
                .frame(width: 228)
                .background(palette.sidebar)
                .taskatyLanguage(.arabic)

                Rectangle().fill(palette.hairline).frame(width: 1)

                ProfileSettingsView(store: store)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(palette.canvas)
                    .taskatyLanguage(.arabic)
            }
            .environment(\.layoutDirection, .leftToRight)
            .frame(width: 960, height: 680)
            .taskatyPalette(palette)
            .environment(\.colorScheme, palette.colorScheme)
            try renderHostedPNG(view, size: NSSize(width: 960, height: 680), appearance: .aqua, to: outputDir.appendingPathComponent("verify_settings_arabic_rtl.png"))
        }

        // 29. Antho Dark Main Window — Left Sidebar, Dead-Center Avatar, Morning Rollover Pill & Editorial Serif
        do {
            let store = makeAnthoRolloverStore(theme: .dark, language: .english)
            let palette = TaskatyPalette.resolve(from: store.settings)
            let view = HStack(spacing: 0) {
                RightSidebarView(
                    store: store,
                    selectedRoute: .constant(.today),
                    outerEdge: .leading,
                    isNewTaskHighlighted: false,
                    onBrandTap: {},
                    onNewTaskTap: {}
                )
                .frame(width: 228)
                .background(palette.sidebar)
                .taskatyLanguage(.english)

                Rectangle().fill(palette.hairline).frame(width: 1)

                TodayTasksView(
                    store: store,
                    forceAvatarOpenForSnapshot: true,
                    forceAvatarPlusHoverForSnapshot: false
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(palette.canvas)
                .taskatyLanguage(.english)
            }
            .environment(\.layoutDirection, .leftToRight)
            .frame(width: 960, height: 660)
            .taskatyPalette(palette)
            .environment(\.colorScheme, palette.colorScheme)
            try renderHostedPNG(view, size: NSSize(width: 960, height: 660), appearance: .darkAqua, to: outputDir.appendingPathComponent("verify_antho_dark_main.png"))
        }

        // 30. Antho Light Settings — Dark Light | Ice Blue | Antho + Editorial Serif Toggle
        do {
            let store = makeDemoStore(theme: .light, accent: .antho, includePreMidnight: false)
            store.updateSettings {
                $0.sidebarPosition = .left
                $0.language = .english
                $0.editorialSerifEnabled = true
                $0.userDisplayName = "Eso"
            }
            let palette = TaskatyPalette.resolve(from: store.settings)
            let view = HStack(spacing: 0) {
                RightSidebarView(
                    store: store,
                    selectedRoute: .constant(.settings),
                    outerEdge: .leading,
                    isNewTaskHighlighted: false,
                    onBrandTap: {},
                    onNewTaskTap: {}
                )
                .frame(width: 228)
                .background(palette.sidebar)
                .taskatyLanguage(.english)

                Rectangle().fill(palette.hairline).frame(width: 1)

                ProfileSettingsView(store: store)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(palette.canvas)
                    .taskatyLanguage(.english)
            }
            .environment(\.layoutDirection, .leftToRight)
            .frame(width: 960, height: 700)
            .taskatyPalette(palette)
            .environment(\.colorScheme, palette.colorScheme)
            try renderHostedPNG(view, size: NSSize(width: 960, height: 700), appearance: .aqua, to: outputDir.appendingPathComponent("verify_antho_light_settings.png"))
        }

        // 31. Dynamic Island — Antho Dark + Active Focus Pulse (21:42 remaining, progress ≈ 0.13)
        do {
            let store = makeDemoStore(theme: .dark, accent: .antho, includePreMidnight: false)
            store.updateSettings {
                $0.language = .english
                $0.editorialSerifEnabled = true
                $0.userDisplayName = "Eso"
            }
            if let first = store.activeTasks.first {
                store.startFocus(taskId: first.id, durationMinutes: 25)
                store.tickFocus(elapsedSeconds: 198)
            }
            let cardHeight = DynamicIslandCardView.estimatedCardHeight(for: store, showsQuickAdd: false)
            let frame = m5Geometry.expandedFrame(cardHeight: cardHeight + 16)
            let view = ZStack(alignment: .top) {
                LinearGradient(
                    colors: [Color(hex: 0x221F1C), Color(hex: 0x151312)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                VStack(spacing: 0) {
                    ZStack {
                        Color.white.opacity(0.05).frame(height: m5Geometry.safeAreaTop)
                        Capsule(style: .continuous)
                            .fill(Color.black)
                            .frame(width: m5Geometry.cutoutRect.width, height: 26)
                    }
                    Spacer()
                }
                DynamicIslandCardView(
                    store: store,
                    geometry: m5Geometry,
                    isExpanded: true,
                    showsQuickAdd: false,
                    forceExpandForSnapshot: true
                )
                .frame(width: frame.width, height: frame.height)
            }
            .frame(width: frame.width + 48, height: frame.height + 16)
            try renderPNG(view, to: outputDir.appendingPathComponent("verify_focus_island_antho.png"))
        }

        // 32. Task Customization Popover — Antho Dark with Focus in Dynamic Island (25m)
        do {
            let store = makeDemoStore(theme: .dark, accent: .antho, includePreMidnight: false)
            store.updateSettings {
                $0.language = .english
                $0.editorialSerifEnabled = true
                $0.userDisplayName = "Eso"
            }
            let palette = TaskatyPalette.resolve(from: store.settings)
            if let task = store.activeTasks.first {
                let view = ZStack {
                    palette.canvas
                    TaskCustomizationPopover(task: task, store: store, onRequestAddStep: {}, onDismiss: {})
                        .padding(20)
                }
                .frame(width: 340, height: 520)
                .taskatyPalette(palette)
                .taskatyLanguage(.english)
                .environment(\.colorScheme, palette.colorScheme)
                try renderHostedPNG(view, size: NSSize(width: 340, height: 520), appearance: .darkAqua, to: outputDir.appendingPathComponent("verify_focus_popover_antho.png"))
            }
        }

        // 33. Antho Dark + Arabic (العربية) RTL + Left Sidebar + Morning Rollover Pill + Editorial Serif
        do {
            let store = makeAnthoRolloverStore(theme: .dark, language: .arabic)
            let palette = TaskatyPalette.resolve(from: store.settings)
            let view = HStack(spacing: 0) {
                RightSidebarView(
                    store: store,
                    selectedRoute: .constant(.today),
                    outerEdge: .leading,
                    isNewTaskHighlighted: false,
                    onBrandTap: {},
                    onNewTaskTap: {}
                )
                .frame(width: 228)
                .background(palette.sidebar)
                .taskatyLanguage(.arabic)

                Rectangle().fill(palette.hairline).frame(width: 1)

                TodayTasksView(
                    store: store,
                    forceAvatarOpenForSnapshot: true,
                    forceAvatarPlusHoverForSnapshot: false
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(palette.canvas)
                .taskatyLanguage(.arabic)
            }
            .environment(\.layoutDirection, .leftToRight)
            .frame(width: 960, height: 660)
            .taskatyPalette(palette)
            .environment(\.colorScheme, palette.colorScheme)
            try renderHostedPNG(view, size: NSSize(width: 960, height: 660), appearance: .darkAqua, to: outputDir.appendingPathComponent("verify_antho_dark_arabic_rtl.png"))
        }

        // 34. Balanced Wings — Hover Fanned Out Around Dead-Center Avatar (Antho Dark)
        do {
            let store = makeBalancedWingsDemoStore(theme: .dark, accent: .antho, language: .english)
            let palette = TaskatyPalette.resolve(from: store.settings)
            let view = HStack(spacing: 0) {
                RightSidebarView(
                    store: store,
                    selectedRoute: .constant(.today),
                    outerEdge: .leading,
                    isNewTaskHighlighted: false,
                    onBrandTap: {},
                    onNewTaskTap: {}
                )
                .frame(width: 228)
                .background(palette.sidebar)
                .taskatyLanguage(.english)

                Rectangle().fill(palette.hairline).frame(width: 1)

                TodayTasksView(
                    store: store,
                    forceAvatarOpenForSnapshot: true,
                    forceAvatarPlusHoverForSnapshot: false
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(palette.canvas)
                .taskatyLanguage(.english)
            }
            .environment(\.layoutDirection, .leftToRight)
            .frame(width: 960, height: 640)
            .taskatyPalette(palette)
            .environment(\.colorScheme, palette.colorScheme)
            try renderHostedPNG(view, size: NSSize(width: 960, height: 640), appearance: .darkAqua, to: outputDir.appendingPathComponent("wings-hover-antho-dark.png"))
        }

        // 35. Balanced Wings Friend Popover — Maya (Private 1:1 Reaction Isolation, Dark)
        do {
            let store = makeBalancedWingsDemoStore(theme: .dark, accent: .antho, language: .english)
            let palette = TaskatyPalette.resolve(from: store.settings)
            if let maya = store.socialState.friends.first(where: { $0.displayName == "Maya" }) {
                let view = ZStack {
                    palette.canvas
                    BalancedWingsFriendPopover(friend: maya, store: store, onClose: {})
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(palette.hairlineStrong, lineWidth: 1)
                        }
                        .shadow(color: Color.black.opacity(0.45), radius: 18, y: 8)
                }
                .frame(width: 360, height: 470)
                .taskatyPalette(palette)
                .taskatyLanguage(.english)
                .environment(\.colorScheme, palette.colorScheme)
                try renderHostedPNG(view, size: NSSize(width: 360, height: 470), appearance: .darkAqua, to: outputDir.appendingPathComponent("wings-friend-popover-dark.png"))
            }
        }

        // 36. Simplified Single-Button Connect Cloudflare Popover — Disconnected (Antho Light)
        do {
            let store = makeBalancedWingsDemoStore(theme: .light, accent: .antho, language: .english)
            store.disconnectCloudflare()
            let palette = TaskatyPalette.resolve(from: store.settings)
            let view = ZStack {
                palette.canvas
                HollowConnectPopover(store: store, onClose: {})
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(palette.hairlineStrong, lineWidth: 1)
                    }
                    .shadow(color: Color.black.opacity(0.14), radius: 18, y: 8)
            }
            .frame(width: 408, height: 360)
            .taskatyPalette(palette)
            .taskatyLanguage(.english)
            .environment(\.colorScheme, palette.colorScheme)
            try renderHostedPNG(view, size: NSSize(width: 408, height: 360), appearance: .aqua, to: outputDir.appendingPathComponent("wings-connect-popover-antho-light.png"))
        }

        // 36b. Simplified Connect Cloudflare Popover — Connected (Antho Dark)
        do {
            let store = makeBalancedWingsDemoStore(theme: .dark, accent: .antho, language: .english)
            store.setSocialConnectionMode(.cloudflare, hubHost: nil)
            let palette = TaskatyPalette.resolve(from: store.settings)
            let view = ZStack {
                palette.canvas
                HollowConnectPopover(store: store, onClose: {})
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(palette.hairlineStrong, lineWidth: 1)
                    }
                    .shadow(color: Color.black.opacity(0.45), radius: 18, y: 8)
            }
            .frame(width: 408, height: 350)
            .taskatyPalette(palette)
            .taskatyLanguage(.english)
            .environment(\.colorScheme, palette.colorScheme)
            try renderHostedPNG(view, size: NSSize(width: 408, height: 350), appearance: .darkAqua, to: outputDir.appendingPathComponent("wings-connect-popover-connected-dark.png"))
        }

        // 37. Balanced Wings — Arabic RTL (Physical-Left Sidebar + Symmetric Wings)
        do {
            let store = makeBalancedWingsDemoStore(theme: .dark, accent: .antho, language: .arabic)
            let palette = TaskatyPalette.resolve(from: store.settings)
            let view = HStack(spacing: 0) {
                RightSidebarView(
                    store: store,
                    selectedRoute: .constant(.today),
                    outerEdge: .leading,
                    isNewTaskHighlighted: false,
                    onBrandTap: {},
                    onNewTaskTap: {}
                )
                .frame(width: 228)
                .background(palette.sidebar)
                .taskatyLanguage(.arabic)

                Rectangle().fill(palette.hairline).frame(width: 1)

                TodayTasksView(
                    store: store,
                    forceAvatarOpenForSnapshot: true,
                    forceAvatarPlusHoverForSnapshot: true
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(palette.canvas)
                .taskatyLanguage(.arabic)
            }
            .environment(\.layoutDirection, .leftToRight)
            .frame(width: 960, height: 640)
            .taskatyPalette(palette)
            .environment(\.colorScheme, palette.colorScheme)
            try renderHostedPNG(view, size: NSSize(width: 960, height: 640), appearance: .darkAqua, to: outputDir.appendingPathComponent("wings-hover-arabic-rtl.png"))
        }

        // 38. Red-Dot Idle Profile — Pending Invite (Zero notification banners/boxes!)
        do {
            let store = makeBalancedWingsInviteDemoStore(theme: .dark, accent: .antho, language: .english)
            let palette = TaskatyPalette.resolve(from: store.settings)
            let view = HStack(spacing: 0) {
                RightSidebarView(
                    store: store,
                    selectedRoute: .constant(.today),
                    outerEdge: .leading,
                    isNewTaskHighlighted: false,
                    onBrandTap: {},
                    onNewTaskTap: {}
                )
                .frame(width: 228)
                .background(palette.sidebar)
                .taskatyLanguage(.english)

                Rectangle().fill(palette.hairline).frame(width: 1)

                TodayTasksView(
                    store: store,
                    forceAvatarOpenForSnapshot: false,
                    forceAvatarPlusHoverForSnapshot: false
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(palette.canvas)
                .taskatyLanguage(.english)
            }
            .environment(\.layoutDirection, .leftToRight)
            .frame(width: 960, height: 640)
            .taskatyPalette(palette)
            .environment(\.colorScheme, palette.colorScheme)
            try renderHostedPNG(view, size: NSSize(width: 960, height: 640), appearance: .darkAqua, to: outputDir.appendingPathComponent("wings-invite-red-dot-idle.png"))
        }

        // 39. Red-Dot Hover Invitation + Balanced Wings with Real Circular Portraits (Antho Dark)
        do {
            let store = makeBalancedWingsInviteDemoStore(theme: .dark, accent: .antho, language: .english)
            let palette = TaskatyPalette.resolve(from: store.settings)
            let view = HStack(spacing: 0) {
                RightSidebarView(
                    store: store,
                    selectedRoute: .constant(.today),
                    outerEdge: .leading,
                    isNewTaskHighlighted: false,
                    onBrandTap: {},
                    onNewTaskTap: {}
                )
                .frame(width: 228)
                .background(palette.sidebar)
                .taskatyLanguage(.english)

                Rectangle().fill(palette.hairline).frame(width: 1)

                TodayTasksView(
                    store: store,
                    forceAvatarOpenForSnapshot: true,
                    forceAvatarPlusHoverForSnapshot: false
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(palette.canvas)
                .taskatyLanguage(.english)
            }
            .environment(\.layoutDirection, .leftToRight)
            .frame(width: 960, height: 640)
            .taskatyPalette(palette)
            .environment(\.colorScheme, palette.colorScheme)
            try renderHostedPNG(view, size: NSSize(width: 960, height: 640), appearance: .darkAqua, to: outputDir.appendingPathComponent("wings-invite-hover-antho-dark.png"))
        }

        // 40. Red-Dot Hover Invitation + Balanced Wings with Real Circular Portraits (Antho Light)
        do {
            let store = makeBalancedWingsInviteDemoStore(theme: .light, accent: .antho, language: .english)
            let palette = TaskatyPalette.resolve(from: store.settings)
            let view = HStack(spacing: 0) {
                RightSidebarView(
                    store: store,
                    selectedRoute: .constant(.today),
                    outerEdge: .leading,
                    isNewTaskHighlighted: false,
                    onBrandTap: {},
                    onNewTaskTap: {}
                )
                .frame(width: 228)
                .background(palette.sidebar)
                .taskatyLanguage(.english)

                Rectangle().fill(palette.hairline).frame(width: 1)

                TodayTasksView(
                    store: store,
                    forceAvatarOpenForSnapshot: true,
                    forceAvatarPlusHoverForSnapshot: false
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(palette.canvas)
                .taskatyLanguage(.english)
            }
            .environment(\.layoutDirection, .leftToRight)
            .frame(width: 960, height: 640)
            .taskatyPalette(palette)
            .environment(\.colorScheme, palette.colorScheme)
            try renderHostedPNG(view, size: NSSize(width: 960, height: 640), appearance: .aqua, to: outputDir.appendingPathComponent("wings-invite-hover-antho-light.png"))
        }

        // 41. Red-Dot Hover Invitation — Arabic RTL (Red Dot Top-Left, Physical-Left Sidebar)
        do {
            let store = makeBalancedWingsInviteDemoStore(theme: .dark, accent: .antho, language: .arabic)
            let palette = TaskatyPalette.resolve(from: store.settings)
            let view = HStack(spacing: 0) {
                RightSidebarView(
                    store: store,
                    selectedRoute: .constant(.today),
                    outerEdge: .leading,
                    isNewTaskHighlighted: false,
                    onBrandTap: {},
                    onNewTaskTap: {}
                )
                .frame(width: 228)
                .background(palette.sidebar)
                .taskatyLanguage(.arabic)

                Rectangle().fill(palette.hairline).frame(width: 1)

                TodayTasksView(
                    store: store,
                    forceAvatarOpenForSnapshot: true,
                    forceAvatarPlusHoverForSnapshot: false
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(palette.canvas)
                .taskatyLanguage(.arabic)
            }
            .environment(\.layoutDirection, .leftToRight)
            .frame(width: 960, height: 640)
            .taskatyPalette(palette)
            .environment(\.colorScheme, palette.colorScheme)
            try renderHostedPNG(view, size: NSSize(width: 960, height: 640), appearance: .darkAqua, to: outputDir.appendingPathComponent("wings-invite-hover-arabic-rtl.png"))
        }
    }

    /// Generates an editorial studio-lit 256×256 portrait encoded via the REAL `PeerAvatarCodec`
    /// pipeline (verifying 256×256 sRGB JPEG, metadata stripping, and SHA-256 verification end-to-end).
    private static func makeStylizedPortraitPeerAvatar(
        topHex: UInt32,
        bottomHex: UInt32,
        glowHex: UInt32,
        silhouetteHex: UInt32,
        rimHex: UInt32
    ) -> Data? {
        let size = 320
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(
            data: nil,
            width: size,
            height: size,
            bitsPerComponent: 8,
            bytesPerRow: size * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }

        func cgColor(_ hex: UInt32, alpha: CGFloat = 1.0) -> CGColor {
            CGColor(
                srgbRed: CGFloat((hex >> 16) & 0xFF) / 255.0,
                green: CGFloat((hex >> 8) & 0xFF) / 255.0,
                blue: CGFloat(hex & 0xFF) / 255.0,
                alpha: alpha
            )
        }

        // Editorial backdrop gradient
        if let bgGrad = CGGradient(
            colorsSpace: colorSpace,
            colors: [cgColor(topHex), cgColor(bottomHex)] as CFArray,
            locations: [0.0, 1.0]
        ) {
            ctx.drawLinearGradient(bgGrad, start: CGPoint(x: 0, y: size), end: CGPoint(x: size, y: 0), options: [])
        }

        // Key studio rim glow
        if let glowGrad = CGGradient(
            colorsSpace: colorSpace,
            colors: [cgColor(glowHex, alpha: 0.72), cgColor(glowHex, alpha: 0.0)] as CFArray,
            locations: [0.0, 1.0]
        ) {
            ctx.drawRadialGradient(
                glowGrad,
                startCenter: CGPoint(x: size * 2 / 3, y: size * 7 / 10),
                startRadius: 6,
                endCenter: CGPoint(x: size * 2 / 3, y: size * 7 / 10),
                endRadius: CGFloat(size) * 0.62,
                options: []
            )
        }

        // Stylized editorial portrait silhouette (shoulders + head with specular rim highlight)
        let shouldersRect = CGRect(x: CGFloat(size) * 0.14, y: -CGFloat(size) * 0.12, width: CGFloat(size) * 0.72, height: CGFloat(size) * 0.56)
        ctx.setFillColor(cgColor(silhouetteHex))
        ctx.fillEllipse(in: shouldersRect)

        let headRect = CGRect(x: CGFloat(size) * 0.31, y: CGFloat(size) * 0.42, width: CGFloat(size) * 0.38, height: CGFloat(size) * 0.40)
        ctx.fillEllipse(in: headRect)

        // Subtle rim catchlight stroke on head upper-right
        ctx.saveGState()
        ctx.addEllipse(in: headRect.insetBy(dx: 1.5, dy: 1.5))
        ctx.setStrokeColor(cgColor(rimHex, alpha: 0.55))
        ctx.setLineWidth(4.5)
        ctx.strokePath()
        ctx.restoreGState()

        guard let cgImage = ctx.makeImage() else { return nil }
        let rep = NSBitmapImageRep(cgImage: cgImage)
        guard let rawPNG = rep.representation(using: .png, properties: [:]) else { return nil }
        let encoded = try? PeerAvatarCodec.encodePeerThumbnail(fromData: rawPNG, crop: ProfileAvatarConfig())
        return encoded?.data
    }

    private static func makeBalancedWingsInviteDemoStore(
        theme: ThemeMode,
        accent: AccentLight,
        language: AppLanguage
    ) -> TaskStore {
        let store = makeBalancedWingsDemoStore(theme: theme, accent: accent, language: language)

        // Encode distinct editorial portraits through the real PeerAvatarCodec pipeline
        let mayaAvatar = makeStylizedPortraitPeerAvatar(
            topHex: 0x3D261F, bottomHex: 0x1A1311, glowHex: 0xD97757, silhouetteHex: 0x201715, rimHex: 0xF3B199
        )
        let omarAvatar = makeStylizedPortraitPeerAvatar(
            topHex: 0x1C2B3B, bottomHex: 0x0F151D, glowHex: 0x86CEFF, silhouetteHex: 0x121922, rimHex: 0xDDF1FF
        )
        let zaraAvatar = makeStylizedPortraitPeerAvatar(
            topHex: 0x362C24, bottomHex: 0x171412, glowHex: 0xE6C098, silhouetteHex: 0x1D1916, rimHex: 0xFAF0E4
        )

        if let maya = store.socialState.friends.first(where: { $0.displayName == "Maya" }),
           let mayaAvatar {
            store.updateFriendAvatar(id: maya.id, avatarData: mayaAvatar)
        }
        if let omar = store.socialState.friends.first(where: { $0.displayName == "Omar" }),
           let omarAvatar {
            store.updateFriendAvatar(id: omar.id, avatarData: omarAvatar)
        }
        _ = store.receivePendingInvite(
            uCode: "TSK-ZARA-7K",
            displayName: language == .arabic ? "سارة" : "Zara",
            requestedCadence: .weekly,
            avatarData: zaraAvatar
        )
        return store
    }

    private static func makeBalancedWingsDemoStore(
        theme: ThemeMode,
        accent: AccentLight,
        language: AppLanguage
    ) -> TaskStore {
        let store = makeDemoStore(theme: theme, accent: accent, includePreMidnight: false)
        store.updateSettings {
            $0.sidebarPosition = .left
            $0.language = language
            $0.editorialSerifEnabled = true
            $0.userDisplayName = "Eso"
        }
        if case .success(let maya) = store.addSocialFriend(uCode: "TSK-MAYA-42", displayName: "Maya") {
            store.setMyReaction(.clap, forFriendId: maya.id)
            store.recordIncomingReaction(.fire, fromFriendId: maya.id)
            store.updateFriendReportCadence(.weekly, includeTaskTitles: false, forFriendId: maya.id)
        }
        if case .success(let omar) = store.addSocialFriend(uCode: "TSK-QMRX-88", displayName: "Omar") {
            store.recordIncomingReaction(.muscle, fromFriendId: omar.id)
            store.updateFriendReportCadence(.daily, includeTaskTitles: false, forFriendId: omar.id)
        }
        return store
    }

    private static func makeAnthoRolloverStore(
        theme: ThemeMode,
        language: AppLanguage
    ) -> TaskStore {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("taskaty-antho-snapshot-\(UUID().uuidString)", isDirectory: true)
        let persistence = PersistenceManager(baseDirectoryURL: tempDir)
        let now = Date()
        let yesterday = Calendar.current.date(byAdding: .hour, value: -18, to: now) ?? now.addingTimeInterval(-64800)
        let archivedYesterday = [
            TaskItem(
                title: language == .arabic ? "مراجعة عرض الإطلاق" : "Review launch deck notes",
                isCompleted: false,
                createdAt: yesterday,
                period: .thisDay,
                sortOrder: 0,
                archivedAt: now.addingTimeInterval(-3600)
            ),
            TaskItem(
                title: language == .arabic ? "إرسال تحديث التصميم" : "Send design sign-off summary",
                isCompleted: false,
                createdAt: yesterday,
                period: .thisDay,
                sortOrder: 1,
                archivedAt: now.addingTimeInterval(-3600)
            )
        ]
        var settings = AppSettings()
        settings.themeMode = theme
        settings.accentLight = .antho
        settings.sidebarPosition = .left
        settings.language = language
        settings.editorialSerifEnabled = true
        settings.userDisplayName = "Eso"
        let seedState = PersistedState(
            schemaVersion: PersistedState.currentSchemaVersion,
            tasks: [],
            archivedTasks: archivedYesterday,
            settings: settings,
            lastSavedAt: now
        )
        try? persistence.save(seedState)

        let store = TaskStore(persistence: persistence, startTimers: false)
        store.seedDemoTasks()
        return store
    }

    private static func makeEmptyStore(
        theme: ThemeMode,
        accent: AccentLight
    ) -> TaskStore {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("taskaty-empty-snapshot-\(UUID().uuidString)", isDirectory: true)
        let persistence = PersistenceManager(baseDirectoryURL: tempDir)
        let store = TaskStore(persistence: persistence, startTimers: false)
        store.updateSettings { settings in
            settings.themeMode = theme
            settings.accentLight = accent
            settings.userDisplayName = "Eso"
        }
        return store
    }

    private static func makeDemoStore(
        theme: ThemeMode,
        accent: AccentLight,
        includePreMidnight: Bool
    ) -> TaskStore {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("taskaty-snapshot-\(UUID().uuidString)", isDirectory: true)
        let persistence = PersistenceManager(baseDirectoryURL: tempDir)
        let store = TaskStore(persistence: persistence, startTimers: false)
        store.updateSettings { settings in
            settings.themeMode = theme
            settings.accentLight = accent
        }
        store.seedDemoTasks()
        if includePreMidnight, let first = store.activeTasks.first {
            store.activePreMidnightPrompt = PreMidnightPrompt(
                taskId: first.id,
                taskTitle: first.title,
                timeUntilMidnight: 2 * 3600 + 14 * 60
            )
        }
        return store
    }

    private static func renderPNG<V: View>(_ view: V, to url: URL) throws {
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2.0
        guard let nsImage = renderer.nsImage,
              let tiff = nsImage.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let pngData = rep.representation(using: .png, properties: [:]) else {
            throw NSError(
                domain: "TaskatySnapshotRenderer",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Failed to encode PNG for \(url.lastPathComponent)"]
            )
        }
        try pngData.write(to: url, options: .atomic)
    }

    /// Renders SwiftUI views containing `ScrollView` / AppKit controls via an offscreen `NSHostingView`
    /// so scroll content and native text fields match the live running macOS app identically.
    private static func renderHostedPNG<V: View>(
        _ view: V,
        size: NSSize,
        appearance: NSAppearance.Name,
        to url: URL
    ) throws {
        let hosting = NSHostingView(rootView: view)
        hosting.frame = NSRect(origin: .zero, size: size)
        hosting.appearance = NSAppearance(named: appearance)

        let window = NSWindow(
            contentRect: NSRect(origin: NSPoint(x: -10000, y: -10000), size: size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.appearance = NSAppearance(named: appearance)
        window.isOpaque = true
        window.contentView = hosting
        window.orderBack(nil)

        // Allow SwiftUI layout pass to settle.
        hosting.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.08))
        hosting.layoutSubtreeIfNeeded()

        let scale: CGFloat = 2.0
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(size.width * scale),
            pixelsHigh: Int(size.height * scale),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            window.close()
            throw NSError(domain: "TaskatySnapshotRenderer", code: 2, userInfo: [NSLocalizedDescriptionKey: "Bitmap allocation failed"])
        }
        rep.size = size
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        window.close()

        guard let pngData = rep.representation(using: .png, properties: [:]) else {
            throw NSError(
                domain: "TaskatySnapshotRenderer",
                code: 3,
                userInfo: [NSLocalizedDescriptionKey: "Failed to encode hosted PNG for \(url.lastPathComponent)"]
            )
        }
        try pngData.write(to: url, options: .atomic)
    }
}
