import AppKit
import SwiftUI
import TaskatyCore

// MARK: - Tasks for Today Canvas (Prototype #1: Obsidian Zen Anchor)

/// Primary workspace canvas implementing the calm, balanced **Obsidian Zen Anchor** layout:
/// - On first launch (`0` tasks), optically centers the greeting, whisper-thin day-horizon
///   ambient line, and persistent `PerimeterProgressRing` card with 3 restrained starter intents.
/// - On `0 → 1` (and `1 → 0`), ONE persistent `PerimeterProgressRing` + composer container glides
///   smoothly between optical center and top-anchored flow with zero unmount or focus flicker.
public struct TodayTasksView: View {
    @Environment(\.taskatyPalette) private var palette

    public let store: TaskStore
    @Binding public var pendingFocusComposer: Bool
    public let onComposerFocusChanged: (Bool) -> Void

    @ViewState private var newTaskTitle = ""
    @ViewState private var createAsProgression = false
    @ViewState private var createAs24Hours = false
    @ViewState private var isArchivedExpanded = false
    @ViewState private var hoveredStarter: StarterIntent?
    @ViewState private var isComposerFocused = false
    @ViewState private var dismissedPredictionKey: String?

    private enum StarterIntent: Equatable {
        case priority
        case progression
        case twentyFourHours
    }

    private let layoutTransition = Animation.spring(
        response: 0.56,
        dampingFraction: 0.84,
        blendDuration: 0.12
    )

    public init(
        store: TaskStore,
        pendingFocusComposer: Binding<Bool> = .constant(false),
        onComposerFocusChanged: @escaping (Bool) -> Void = { _ in }
    ) {
        self.store = store
        self._pendingFocusComposer = pendingFocusComposer
        self.onComposerFocusChanged = onComposerFocusChanged
    }

    private var isEmpty: Bool {
        store.activeTasks.isEmpty
    }

    private var formattedTodayDate: String {
        let formatter = DateFormatter()
        formatter.dateFormat = "EEE, MMM d"
        return formatter.string(from: Date())
    }

    private var greetingText: String {
        let hour = Calendar.current.component(.hour, from: store.lastSweepDate)
        let prefix: String
        if hour < 12 {
            prefix = "Good morning"
        } else if hour < 17 {
            prefix = "Good afternoon"
        } else {
            prefix = "Good evening"
        }
        return "\(prefix), \(store.effectiveDisplayName)"
    }

    private var leftHeaderPadding: CGFloat {
        // Extra left clearance for macOS traffic lights when sidebar is docked on the right
        store.settings.sidebarPosition == .right ? 84 : 26
    }

    public var body: some View {
        VStack(spacing: 0) {
            headerBar

            Rectangle()
                .fill(palette.hairline)
                .frame(height: 1)

            GeometryReader { geo in
                let centeredPadding = max(24, (geo.size.height - 320) * 0.40)

                ScrollView {
                    VStack(alignment: .center, spacing: 0) {
                        // Top breathing spacer glides smoothly between optical center and top flow
                        Color.clear
                            .frame(height: isEmpty ? centeredPadding : 22)

                        VStack(alignment: .leading, spacing: 18) {
                            if let prompt = store.activePreMidnightPrompt {
                                PreMidnightBannerView(
                                    prompt: prompt,
                                    onSwitchTo24h: {
                                        withAnimation(TaskatyMetrics.springSnappy) {
                                            store.switchTaskTo24h(taskId: prompt.taskId)
                                        }
                                    },
                                    onDismiss: {
                                        withAnimation(TaskatyMetrics.easeHover) {
                                            store.dismissPreMidnightPrompt()
                                        }
                                    }
                                )
                            }

                            // Zen greeting + whisper-thin day-horizon ambient line (collapses smoothly when tasks exist)
                            zenHeaderSection
                                .opacity(isEmpty ? 1.0 : 0.0)
                                .scaleEffect(isEmpty ? 1.0 : 0.96, anchor: .bottom)
                                .frame(maxHeight: isEmpty ? 112 : 0)
                                .clipped()
                                .allowsHitTesting(isEmpty)

                            // ONE persistent PerimeterProgressRing + composer container across 0 ↔ 1+ tasks
                            todayContainerWithPerimeterRing

                            if !store.archivedTasks.isEmpty {
                                archivedFooter
                            }
                        }
                        .padding(.horizontal, 26)
                        .padding(.bottom, 28)
                        .frame(maxWidth: isEmpty ? 680 : 820, alignment: .leading)
                        .frame(maxWidth: .infinity, alignment: .center)
                    }
                    .frame(minHeight: geo.size.height, alignment: .top)
                }
            }
            .animation(layoutTransition, value: isEmpty)
        }
        .onAppear {
            consumePendingComposerFocusIfNeeded()
        }
        .onChange(of: pendingFocusComposer) { _, _ in
            consumePendingComposerFocusIfNeeded()
        }
        .onChange(of: isComposerFocused) { _, focused in
            onComposerFocusChanged(focused)
        }
        .onDisappear {
            if !pendingFocusComposer {
                onComposerFocusChanged(false)
            }
        }
    }

    private var activePrediction: TaskTitlePrediction? {
        guard !newTaskTitle.isEmpty,
              dismissedPredictionKey != newTaskTitle else {
            return nil
        }
        return store.predictTaskTitle(for: newTaskTitle)
    }

    private func consumePendingComposerFocusIfNeeded() {
        guard pendingFocusComposer else { return }
        pendingFocusComposer = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            isComposerFocused = true
        }
    }

    // MARK: - Top Header Bar

    private var headerBar: some View {
        HStack(alignment: .center, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("Tasks for Today")
                    .font(TaskatyTypography.windowTitle)
                    .foregroundStyle(palette.textPrimary)

                Text(formattedTodayDate)
                    .font(TaskatyTypography.caption)
                    .foregroundStyle(palette.textTertiary)
            }

            Spacer(minLength: 12)

            if store.totalTaskCount > 0 {
                Text("\(store.completedTaskCount) / \(store.totalTaskCount)")
                    .font(TaskatyTypography.numeric)
                    .foregroundStyle(palette.textSecondary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background {
                        RoundedRectangle(cornerRadius: TaskatyMetrics.radiusPill, style: .continuous)
                            .fill(palette.card)
                    }
                    .overlay {
                        RoundedRectangle(cornerRadius: TaskatyMetrics.radiusPill, style: .continuous)
                            .strokeBorder(palette.hairline, lineWidth: 0.75)
                    }
                    .transition(.opacity.combined(with: .scale(scale: 0.92)))
            }
        }
        .padding(.leading, leftHeaderPadding)
        .padding(.trailing, 26)
        .frame(height: 60)
        .background(palette.canvas)
    }

    // MARK: - Zen Greeting + Day-Horizon Ambient Line

    private var zenHeaderSection: some View {
        let clampedProgress = CGFloat(min(max(store.dayProgress, 0.02), 0.98))
        let lineWidth: CGFloat = 240

        return VStack(spacing: 0) {
            Text(greetingText)
                .font(.system(size: 24, weight: .semibold))
                .tracking(-0.45)
                .foregroundStyle(palette.textPrimary)
                .lineLimit(1)
                .truncationMode(.tail)
                .padding(.bottom, 6)

            Text("Your day is clear — start with what matters most.")
                .font(TaskatyTypography.taskTitle)
                .foregroundStyle(palette.textSecondary)
                .padding(.bottom, 18)

            // Whisper-thin ambient day-horizon line with glowing pearl marker (zero countdown clutter)
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(
                        LinearGradient(
                            stops: [
                                .init(color: .clear, location: 0.0),
                                .init(
                                    color: palette.isDark
                                        ? Color.white.opacity(0.20)
                                        : Color.black.opacity(0.16),
                                    location: 0.20
                                ),
                                .init(
                                    color: palette.isDark
                                        ? Color.white.opacity(0.20)
                                        : Color.black.opacity(0.16),
                                    location: 0.80
                                ),
                                .init(color: .clear, location: 1.0)
                            ],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(width: lineWidth, height: 1)

                // Active elapsed segment whisper
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [.clear, palette.lightCore.opacity(palette.isDark ? 0.55 : 0.45)],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(width: lineWidth * clampedProgress, height: 1.25)

                // Glowing pearl marker positioned at current dayProgress
                Circle()
                    .fill(palette.isDark ? palette.lightCore : palette.textPrimary)
                    .frame(width: 4.5, height: 4.5)
                    .shadow(
                        color: palette.isDark ? palette.lightBloom.opacity(0.85) : .clear,
                        radius: 4.5
                    )
                    .offset(x: max(0, lineWidth * clampedProgress - 2.25))
            }
            .frame(width: lineWidth, height: 10)
            .padding(.bottom, 8)
        }
        .frame(maxWidth: .infinity, alignment: .center)
        .multilineTextAlignment(.center)
        .help("\(store.formattedTimeUntilMidnight) until 12:00 AM reset")
    }

    // MARK: - Persistent Today's Tasks Container inside PerimeterProgressRing

    private var todayContainerWithPerimeterRing: some View {
        PerimeterProgressRing(
            progress: store.dayProgress,
            cornerRadius: TaskatyMetrics.radiusCard + 4,
            lineWidth: 3.25,
            ringPadding: 6,
            showsLeadingTip: true,
            showsGlow: true
        ) {
            VStack(alignment: .leading, spacing: 14) {
                quickAddComposer

                // Calm starter intent cards shown only when empty (fade out cleanly on 0 → 1)
                if isEmpty {
                    starterIntentsRow
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                } else {
                    tasksListSection
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .smokedGlassSurface(cornerRadius: TaskatyMetrics.radiusCard, elevated: false)
        }
        .help("\(store.formattedTimeUntilMidnight) until 12:00 AM reset")
    }

    // MARK: - Quick-Add Inline Row

    private var quickAddComposer: some View {
        HStack(spacing: 10) {
            Image(systemName: createAsProgression
                  ? "point.topleft.down.to.point.bottomright.curvepath"
                  : (createAs24Hours ? "clock.arrow.circlepath" : "plus"))
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(isComposerFocused ? palette.textPrimary : palette.textSecondary)
                .frame(width: 24, height: 24)

            PredictiveTaskTextField(
                text: $newTaskTitle,
                placeholder: composerPlaceholder,
                prediction: activePrediction,
                font: .systemFont(ofSize: 13.5, weight: .regular),
                textColor: NSColor(palette.textPrimary),
                placeholderColor: NSColor(palette.textTertiary),
                ghostColor: NSColor(palette.textSecondary.opacity(palette.isDark ? 0.42 : 0.48)),
                isFocused: $isComposerFocused,
                onSubmit: {
                    submitNewTask()
                },
                onAcceptPrediction: { _ in
                    dismissedPredictionKey = nil
                },
                onDismissPrediction: {
                    dismissedPredictionKey = newTaskTitle
                }
            )
            .frame(height: 22)
            .onChange(of: newTaskTitle) { _, _ in
                if dismissedPredictionKey != nil && dismissedPredictionKey != newTaskTitle {
                    dismissedPredictionKey = nil
                }
            }

            // Whisper-subtle clickable Tab badge shown ONLY while a ghost prediction is active
            if let prediction = activePrediction {
                Button {
                    newTaskTitle = prediction.canonicalTitle
                    dismissedPredictionKey = nil
                    isComposerFocused = true
                } label: {
                    KeycapBadge("Tab")
                }
                .buttonStyle(.plain)
                .help("Press Tab or tap to complete “\(prediction.canonicalTitle)”")
                .transition(.opacity.combined(with: .scale(scale: 0.90)))
            }

            // Compact removable 24h mode pill (only visible when toggled via starter or shortcut)
            if createAs24Hours {
                Button {
                    withAnimation(TaskatyMetrics.springSnappy) {
                        createAs24Hours = false
                    }
                    isComposerFocused = true
                } label: {
                    HStack(spacing: 4) {
                        Text("24h")
                            .font(TaskatyTypography.micro.weight(.semibold))
                        Image(systemName: "xmark")
                            .font(.system(size: 8.5, weight: .bold))
                    }
                    .foregroundStyle(palette.textPrimary)
                    .padding(.horizontal, 7)
                    .frame(height: 22)
                    .background {
                        RoundedRectangle(cornerRadius: TaskatyMetrics.radiusKeycap, style: .continuous)
                            .fill(palette.interactiveHover)
                    }
                    .overlay {
                        RoundedRectangle(cornerRadius: TaskatyMetrics.radiusKeycap, style: .continuous)
                            .strokeBorder(palette.hairlineStrong, lineWidth: 0.75)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Task will stay active for 24 hours. Click to revert to This Day.")
            }

            // Optional compact toggle to create a Progression directly
            Button {
                withAnimation(TaskatyMetrics.springSnappy) {
                    createAsProgression.toggle()
                }
                isComposerFocused = true
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "point.topleft.down.to.point.bottomright.curvepath")
                        .font(.system(size: 10.5, weight: .medium))
                    if createAsProgression {
                        Text("Progression")
                            .font(TaskatyTypography.micro)
                    }
                }
                .foregroundStyle(createAsProgression ? palette.textPrimary : palette.textTertiary)
                .padding(.horizontal, createAsProgression ? 8 : 6)
                .frame(height: 24)
                .background {
                    RoundedRectangle(cornerRadius: TaskatyMetrics.radiusKeycap, style: .continuous)
                        .fill(createAsProgression ? palette.interactiveHover : Color.clear)
                }
                .overlay {
                    if createAsProgression {
                        RoundedRectangle(cornerRadius: TaskatyMetrics.radiusKeycap, style: .continuous)
                            .strokeBorder(palette.hairlineStrong, lineWidth: 0.75)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(createAsProgression ? "Creating a multi-step Progression task" : "Toggle to create a multi-step Progression task")

            if !newTaskTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Button {
                    submitNewTask()
                } label: {
                    KeycapBadge("↵")
                }
                .buttonStyle(.plain)
                .transition(.opacity.combined(with: .scale(scale: 0.92)))
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 44)
        .background {
            RoundedRectangle(cornerRadius: TaskatyMetrics.radiusRow, style: .continuous)
                .fill(isComposerFocused ? palette.cardElevated : palette.interactive.opacity(palette.isDark ? 0.55 : 0.72))
        }
        .overlay {
            RoundedRectangle(cornerRadius: TaskatyMetrics.radiusRow, style: .continuous)
                .strokeBorder(
                    isComposerFocused ? palette.specularTop.opacity(0.65) : palette.hairline,
                    lineWidth: isComposerFocused ? 1 : 0.75
                )
        }
        .animation(TaskatyMetrics.easeHover, value: isComposerFocused)
    }

    private var composerPlaceholder: String {
        if createAsProgression {
            return "Add a progression task…"
        }
        if createAs24Hours {
            return "Add a 24-hour task…"
        }
        return "Add a task for today…"
    }

    // MARK: - 3 Restrained Starter Intent Cards (First Launch Only)

    private var starterIntentsRow: some View {
        HStack(spacing: 8) {
            starterChip(
                id: .priority,
                icon: "plus.circle",
                title: "Add today's priority",
                subtitle: "Resets at 12:00 AM"
            ) {
                createAsProgression = false
                createAs24Hours = false
                isComposerFocused = true
            }

            starterChip(
                id: .progression,
                icon: "point.topleft.down.to.point.bottomright.curvepath",
                title: "Start a progression",
                subtitle: "Interactive milestone track"
            ) {
                withAnimation(layoutTransition) {
                    _ = store.addTask(
                        title: "Focus milestone",
                        period: .thisDay,
                        isProgression: true,
                        steps: [
                            "Define the outcome",
                            "Build the core piece",
                            "Review and wrap up"
                        ]
                    )
                }
            }

            starterChip(
                id: .twentyFourHours,
                icon: "clock.arrow.circlepath",
                title: "Add a 24h task",
                subtitle: "Carries past midnight"
            ) {
                withAnimation(TaskatyMetrics.springSnappy) {
                    createAsProgression = false
                    createAs24Hours = true
                }
                isComposerFocused = true
            }
        }
        .padding(.top, 2)
    }

    private func starterChip(
        id: StarterIntent,
        icon: String,
        title: String,
        subtitle: String,
        action: @escaping () -> Void
    ) -> some View {
        let isHovered = hoveredStarter == id

        return Button(action: action) {
            VStack(alignment: .leading, spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(isHovered ? palette.textPrimary : palette.textTertiary)

                Text(title)
                    .font(TaskatyTypography.stepTitle.weight(.medium))
                    .foregroundStyle(palette.textPrimary)
                    .lineLimit(1)

                Text(subtitle)
                    .font(TaskatyTypography.micro)
                    .foregroundStyle(palette.textTertiary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(
                        palette.isDark
                            ? Color.white.opacity(isHovered ? 0.055 : 0.022)
                            : Color.black.opacity(isHovered ? 0.045 : 0.018)
                    )
            }
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(
                        isHovered ? palette.hairlineStrong : palette.hairline,
                        lineWidth: 0.75
                    )
            }
            .offset(y: isHovered ? -1 : 0)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(TaskatyMetrics.easeHover) {
                hoveredStarter = hovering ? id : (hoveredStarter == id ? nil : hoveredStarter)
            }
        }
    }

    // MARK: - Tasks List

    private var tasksListSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !store.standardTasks.isEmpty {
                VStack(spacing: 2) {
                    ForEach(store.standardTasks) { task in
                        TaskRowView(task: task, store: store)
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                }
            }

            if !store.progressionTasks.isEmpty {
                if !store.standardTasks.isEmpty {
                    Rectangle()
                        .fill(palette.hairline)
                        .frame(height: 1)
                        .padding(.horizontal, 4)
                }

                VStack(alignment: .leading, spacing: 10) {
                    Text("Progressions")
                        .taskatySectionLabel(palette: palette)
                        .padding(.horizontal, 4)

                    ForEach(store.progressionTasks) { task in
                        ProgressionCardView(task: task, store: store)
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                }
            }
        }
    }

    // MARK: - Collapsible Earlier / Archived History

    private var archivedFooter: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                withAnimation(TaskatyMetrics.springSnappy) {
                    isArchivedExpanded.toggle()
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: isArchivedExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(palette.textTertiary)

                    Text("Earlier / Archived")
                        .taskatySectionLabel(palette: palette)

                    Text("\(store.archivedTasks.count)")
                        .font(TaskatyTypography.numericSmall)
                        .foregroundStyle(palette.textTertiary)

                    Spacer()

                    if isArchivedExpanded {
                        Button("Clear") {
                            withAnimation(TaskatyMetrics.easeHover) {
                                store.clearArchivedTasks()
                            }
                        }
                        .buttonStyle(.plain)
                        .font(TaskatyTypography.micro)
                        .foregroundStyle(palette.textTertiary)
                    }
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isArchivedExpanded {
                VStack(spacing: 4) {
                    ForEach(store.archivedTasks) { item in
                        HStack(spacing: 10) {
                            Image(systemName: item.isCompleted ? "checkmark.circle.fill" : "clock.arrow.circlepath")
                                .font(.system(size: 13))
                                .foregroundStyle(palette.textMuted)

                            Text(item.title)
                                .font(TaskatyTypography.stepTitle)
                                .foregroundStyle(palette.textSecondary)
                                .lineLimit(1)

                            Spacer(minLength: 8)

                            Button("Restore") {
                                withAnimation(layoutTransition) {
                                    _ = store.restoreArchivedTask(taskId: item.id, period: .thisDay)
                                }
                            }
                            .buttonStyle(.plain)
                            .font(TaskatyTypography.micro)
                            .foregroundStyle(palette.textPrimary)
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

                            Button {
                                withAnimation(TaskatyMetrics.easeHover) {
                                    store.deleteArchivedTask(taskId: item.id)
                                }
                            } label: {
                                Image(systemName: "trash")
                                    .font(.system(size: 11))
                                    .foregroundStyle(palette.textMuted)
                                    .frame(width: 24, height: 24)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Delete archived task")
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background {
                            RoundedRectangle(cornerRadius: TaskatyMetrics.radiusRow, style: .continuous)
                                .fill(palette.card.opacity(0.65))
                        }
                        .overlay {
                            RoundedRectangle(cornerRadius: TaskatyMetrics.radiusRow, style: .continuous)
                                .strokeBorder(palette.hairline, lineWidth: 0.75)
                        }
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(.top, 4)
    }

    // MARK: - Actions

    private func submitNewTask() {
        let trimmed = newTaskTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        let targetPeriod: TaskPeriod = createAs24Hours ? .twentyFourHours : .thisDay
        let asProgression = createAsProgression

        withAnimation(layoutTransition) {
            _ = store.addTask(
                title: trimmed,
                period: targetPeriod,
                isProgression: asProgression
            )
        }
        newTaskTitle = ""
        dismissedPredictionKey = nil
        isComposerFocused = true
    }
}
