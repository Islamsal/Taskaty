import SwiftUI
import TaskatyCore

/// Reports the exact rendered height of the floating Dynamic Island card so the host `NSPanel`
/// always sizes tightly around it with generous shadow/glow clearance and ZERO bottom clipping.
private struct DynamicIslandCardHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

/// Collapsed & expanded SwiftUI surface rendered inside the transparent floating `DynamicIslandPanel`.
///
/// Design rules:
/// - **True floating box** directly below the hardware Dynamic Island / camera pill — NO giant
///   black background slab extending around all edges!
/// - **Collapsed state**: Invisible hover/tap trigger aligned flush over the camera pill with only
///   a whisper-subtle thin luminous micro-indicator tucked beneath it (never blocking menu bar items).
/// - **NO orange "Reminders" header** — starts directly with **"Tasks for Today"**.
/// - **Default Dark Theme** (deep obsidian floating card + glowing white perimeter ring), switching
///   smoothly to **Warm Ivory Light Theme** (`#FDFBF7` floating card + crisp charcoal perimeter ring).
/// - **Zero direct countdown text** — surrounding `PerimeterProgressRing` alone conveys day progress.
public struct DynamicIslandCardView: View {
    public let store: TaskStore
    public let geometry: NotchGeometry
    public let isExpanded: Bool
    public let isHoveringCollapsed: Bool
    public let showsQuickAdd: Bool
    public let onToggleExpand: () -> Void
    public let onOpenMainWindow: () -> Void
    public let onSetQuickAddVisible: (Bool) -> Void
    public let onSubmitQuickAdd: (String) -> Void
    public let onTaskInteraction: () -> Void
    public let onMeasuredHeightChange: (CGFloat) -> Void
    public let forceExpandForSnapshot: Bool

    @ViewState private var quickAddText: String
    @ViewState private var isQuickAddFocused: Bool = false
    @ViewState private var dismissedPredictionDraft: String?

    public init(
        store: TaskStore,
        geometry: NotchGeometry,
        isExpanded: Bool,
        isHoveringCollapsed: Bool = false,
        showsQuickAdd: Bool,
        initialQuickAddText: String = "",
        onToggleExpand: @escaping () -> Void = {},
        onOpenMainWindow: @escaping () -> Void = {},
        onSetQuickAddVisible: @escaping (Bool) -> Void = { _ in },
        onSubmitQuickAdd: @escaping (String) -> Void = { _ in },
        onTaskInteraction: @escaping () -> Void = {},
        onMeasuredHeightChange: @escaping (CGFloat) -> Void = { _ in },
        forceExpandForSnapshot: Bool = false
    ) {
        self.store = store
        self.geometry = geometry
        self.isExpanded = isExpanded
        self.isHoveringCollapsed = isHoveringCollapsed
        self.showsQuickAdd = showsQuickAdd
        self.onToggleExpand = onToggleExpand
        self.onOpenMainWindow = onOpenMainWindow
        self.onSetQuickAddVisible = onSetQuickAddVisible
        self.onSubmitQuickAdd = onSubmitQuickAdd
        self.onTaskInteraction = onTaskInteraction
        self.onMeasuredHeightChange = onMeasuredHeightChange
        self.forceExpandForSnapshot = forceExpandForSnapshot
        self._quickAddText = State(initialValue: initialQuickAddText)
    }

    private var palette: TaskatyPalette {
        TaskatyPalette.resolve(from: store.settings)
    }

    private var effectivelyExpanded: Bool {
        forceExpandForSnapshot || isExpanded
    }

    /// Fallback height estimate before the first layout measurement pass reports exact height.
    public static func estimatedCardHeight(
        for store: TaskStore,
        showsQuickAdd: Bool
    ) -> CGFloat {
        let headerAndFooter: CGFloat = 104
        let preMidnightHeight: CGFloat = store.activePreMidnightPrompt != nil ? 76 : 0
        let quickAddHeight: CGFloat = showsQuickAdd ? 52 : 0

        let taskRowsHeight: CGFloat
        if store.activeTasks.isEmpty {
            taskRowsHeight = 52
        } else {
            var sum: CGFloat = 0
            for task in store.activeTasks {
                if task.isProgression && !task.steps.isEmpty {
                    sum += 108
                } else {
                    sum += 42
                }
            }
            taskRowsHeight = min(sum, 320)
        }

        return headerAndFooter + preMidnightHeight + quickAddHeight + taskRowsHeight
    }

    /// Legacy estimate shim returning total height including top bridge & bottom shadow gutter.
    public static func estimatedExpandedHeight(
        for store: TaskStore,
        geometry: NotchGeometry,
        showsQuickAdd: Bool
    ) -> CGFloat {
        geometry.topBridgeHeight + estimatedCardHeight(for: store, showsQuickAdd: showsQuickAdd) + geometry.bottomShadowGutter
    }

    public var body: some View {
        ZStack(alignment: .top) {
            if effectivelyExpanded {
                VStack(spacing: 0) {
                    // Invisible hover bridge spanning the hardware camera pill & tiny gap
                    // so moving the cursor from the camera down into the floating box never triggers mouseExited.
                    Color.clear
                        .frame(width: geometry.expandedCardWidth, height: geometry.topBridgeHeight)
                        .contentShape(Rectangle())

                    floatingExpandedCard
                        .frame(width: geometry.expandedCardWidth)
                        .background {
                            GeometryReader { proxy in
                                Color.clear.preference(
                                    key: DynamicIslandCardHeightKey.self,
                                    value: proxy.size.height
                                )
                            }
                        }

                    // Bottom transparent shadow gutter ensuring 100% of ring glow & shadow stay unclipped.
                    Color.clear
                        .frame(height: geometry.bottomShadowGutter)
                        .allowsHitTesting(false)
                }
                .padding(.horizontal, geometry.horizontalShadowGutter)
                .frame(maxWidth: .infinity, alignment: .top)
                .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .top)))
            } else {
                collapsedTrigger
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onPreferenceChange(DynamicIslandCardHeightKey.self) { height in
            if height > 20 {
                onMeasuredHeightChange(height)
            }
        }
        .taskatyPalette(palette)
        .environment(\.colorScheme, palette.colorScheme)
        .onChange(of: showsQuickAdd) { _, visible in
            if visible {
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 60_000_000)
                    isQuickAddFocused = true
                }
            } else {
                isQuickAddFocused = false
                dismissedPredictionDraft = nil
                if !forceExpandForSnapshot {
                    quickAddText = ""
                }
            }
        }
        .onChange(of: quickAddText) { _, newValue in
            if let dismissed = dismissedPredictionDraft, dismissed != newValue {
                dismissedPredictionDraft = nil
            }
        }
    }

    // MARK: - Collapsed State (Transparent Trigger Over Camera Pill + Whisper-Subtle Indicator)

    private var collapsedTrigger: some View {
        let incompleteCount = store.incompleteTasks.count
        let indicatorOpacity: Double = isHoveringCollapsed
            ? 0.95
            : (incompleteCount > 0 ? 0.56 : 0.22)

        return Button {
            onToggleExpand()
        } label: {
            ZStack(alignment: .bottom) {
                // Fully transparent hit target spanning the physical camera pill.
                Color.clear
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())

                // Whisper-subtle luminous filament tucked directly along the bottom lip of the camera pill.
                // On non-notch displays, show a tiny tasteful pill dot instead.
                if geometry.hasHardwareCutout {
                    Capsule(style: .continuous)
                        .fill(
                            incompleteCount > 0
                                ? palette.lightEmitter.opacity(indicatorOpacity)
                                : Color.white.opacity(indicatorOpacity)
                        )
                        .frame(
                            width: isHoveringCollapsed ? 42 : 28,
                            height: isHoveringCollapsed ? 3.0 : 2.2
                        )
                        .shadow(
                            color: incompleteCount > 0
                                ? palette.lightBloom.opacity(isHoveringCollapsed ? 0.85 : 0.55)
                                : .clear,
                            radius: isHoveringCollapsed ? 5 : 3
                        )
                        .padding(.bottom, 2)
                } else {
                    Capsule(style: .continuous)
                        .fill(Color(hex: 0x0A0A0D).opacity(0.92))
                        .frame(width: 72, height: 22)
                        .overlay {
                            Capsule(style: .continuous)
                                .strokeBorder(Color.white.opacity(isHoveringCollapsed ? 0.26 : 0.14), lineWidth: 0.75)
                        }
                        .overlay {
                            HStack(spacing: 5) {
                                Circle()
                                    .fill(incompleteCount > 0 ? palette.lightEmitter : Color.white.opacity(0.45))
                                    .frame(width: 5, height: 5)
                                if incompleteCount > 0 {
                                    Text("\(incompleteCount)")
                                        .font(.system(size: 10.5, weight: .semibold, design: .rounded).monospacedDigit())
                                        .foregroundStyle(Color.white.opacity(0.88))
                                }
                            }
                        }
                        .padding(.top, 6)
                        .frame(maxHeight: .infinity, alignment: .top)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(TaskatyMetrics.easeHover, value: isHoveringCollapsed)
        .accessibilityLabel("Expand Taskaty Dynamic Island")
        .accessibilityValue("\(incompleteCount) tasks remaining")
    }

    // MARK: - Floating Expanded Box ("Tasks for Today" + Surrounding Perimeter Day-Progress Ring)

    private var floatingExpandedCard: some View {
        let outerRadius: CGFloat = geometry.bottomCornerRadius
        let outerShape = RoundedRectangle(cornerRadius: outerRadius, style: .continuous)

        return PerimeterProgressRing(
            progress: store.dayProgress,
            cornerRadius: outerRadius,
            lineWidth: 2.75,
            ringPadding: 4.5,
            showsLeadingTip: true,
            showsGlow: palette.isDark,
            forceDarkRing: false,
            palette: palette
        ) {
            VStack(alignment: .leading, spacing: 10) {
                headerRow

                if let prompt = store.activePreMidnightPrompt {
                    preMidnightBanner(prompt: prompt)
                }

                taskListSection

                if showsQuickAdd {
                    inlineQuickAddBar
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                }

                footerRow
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: outerRadius - 4, style: .continuous)
                    .fill(palette.islandCard)
                    .overlay {
                        RoundedRectangle(cornerRadius: outerRadius - 4, style: .continuous)
                            .strokeBorder(
                                palette.isDark
                                    ? Color.white.opacity(0.08)
                                    : Color.black.opacity(0.07),
                                lineWidth: 0.75
                            )
                    }
            }
            .clipShape(RoundedRectangle(cornerRadius: outerRadius - 4, style: .continuous))
        }
        .background {
            // Crisp floating backdrop fitted tightly to the perimeter ring — NO giant black outer slab!
            outerShape
                .fill(palette.isDark ? Color(hex: 0x0B0B0E).opacity(0.96) : palette.islandCard.opacity(0.98))
                .overlay {
                    outerShape
                        .strokeBorder(
                            palette.isDark
                                ? Color.white.opacity(0.11)
                                : Color.black.opacity(0.08),
                            lineWidth: 0.75
                        )
                }
        }
        .shadow(
            color: Color.black.opacity(palette.isDark ? 0.56 : 0.18),
            radius: palette.isDark ? 18 : 16,
            x: 0,
            y: 9
        )
        .help("\(store.formattedTimeUntilMidnight) until 12:00 AM reset")
        .animation(TaskatyMetrics.springSnappy, value: showsQuickAdd)
        .animation(TaskatyMetrics.springSnappy, value: store.activePreMidnightPrompt != nil)
    }

    // MARK: - Card Header (Starts Directly With "Tasks for Today")

    private var headerRow: some View {
        HStack(alignment: .center, spacing: 8) {
            Text("Tasks for Today")
                .font(.system(size: 17, weight: .bold, design: .default))
                .foregroundStyle(palette.textPrimary)
                .lineLimit(1)

            Spacer(minLength: 6)

            if store.totalTaskCount > 0 {
                Text("\(store.completedTaskCount)/\(store.totalTaskCount)")
                    .font(TaskatyTypography.numericSmall)
                    .foregroundStyle(palette.textSecondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background {
                        Capsule(style: .continuous)
                            .fill(palette.interactive)
                    }
                    .overlay {
                        Capsule(style: .continuous)
                            .strokeBorder(palette.hairline, lineWidth: 0.75)
                    }
            }

            Button {
                onTaskInteraction()
                onOpenMainWindow()
            } label: {
                Image(systemName: "arrow.up.forward.square")
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(palette.textSecondary)
                    .frame(width: 28, height: 28)
                    .background {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(palette.interactive.opacity(0.7))
                    }
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Open Taskaty window")
            .accessibilityLabel("Open Taskaty main window")
        }
    }

    // MARK: - Pre-Midnight 3-Hour Warning Banner

    private func preMidnightBanner(prompt: PreMidnightPrompt) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Image(systemName: "moon.stars")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(palette.warning)
                Text("\(prompt.formattedRemaining) until midnight reset")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(palette.textPrimary)
                    .lineLimit(1)
            }

            HStack(spacing: 6) {
                Button {
                    onTaskInteraction()
                    store.switchTaskTo24h(taskId: prompt.taskId)
                } label: {
                    Text("Switch to 24h")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(palette.isDark ? Color(hex: 0x0E0E10) : Color(hex: 0xFDFBF7))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background {
                            Capsule(style: .continuous)
                                .fill(palette.textPrimary)
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Button {
                    onTaskInteraction()
                    store.dismissPreMidnightPrompt()
                } label: {
                    Text("Keep This Day")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(palette.textSecondary)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background {
                            Capsule(style: .continuous)
                                .fill(palette.interactive)
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(palette.warning.opacity(palette.isDark ? 0.13 : 0.10))
                .overlay {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .strokeBorder(palette.warning.opacity(0.32), lineWidth: 0.75)
                }
        }
    }

    // MARK: - Task List

    private var taskListSection: some View {
        Group {
            if store.activeTasks.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(palette.textTertiary)
                    Text("All clear for today. Tap + to add a task.")
                        .font(TaskatyTypography.caption)
                        .foregroundStyle(palette.textSecondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 12)
            } else if forceExpandForSnapshot || store.activeTasks.count <= 5 {
                taskRowsStack
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    taskRowsStack
                }
                .frame(maxHeight: 286)
            }
        }
    }

    private var taskRowsStack: some View {
        VStack(spacing: 6) {
            ForEach(store.activeTasks) { task in
                if task.isProgression && !task.steps.isEmpty {
                    progressionTaskRow(task)
                } else {
                    standardTaskRow(task)
                }
            }
        }
        .padding(.vertical, 1)
    }

    private func standardTaskRow(_ task: TaskItem) -> some View {
        HStack(spacing: 8) {
            CheckCircleControl(
                isChecked: task.isCompleted,
                size: 17,
                hitTargetSize: 28,
                accessibilityLabel: "Toggle \(task.title)",
                palette: palette
            ) {
                onTaskInteraction()
                withAnimation(TaskatyMetrics.springSnappy) {
                    store.toggleTaskCompletion(taskId: task.id)
                }
            }

            Button {
                onTaskInteraction()
                withAnimation(TaskatyMetrics.springSnappy) {
                    store.toggleTaskCompletion(taskId: task.id)
                }
            } label: {
                HStack(spacing: 6) {
                    Text(task.title)
                        .font(TaskatyTypography.taskTitleMedium)
                        .foregroundStyle(task.isCompleted ? palette.textCompleted : palette.textPrimary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)

                    Spacer(minLength: 4)

                    if task.period != .thisDay {
                        Text(task.period.shortLabel)
                            .font(.system(size: 10, weight: .medium).monospacedDigit())
                            .foregroundStyle(palette.textTertiary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background {
                                Capsule(style: .continuous)
                                    .fill(palette.interactive)
                            }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.vertical, 2)
        .padding(.horizontal, 2)
    }

    // MARK: - Crumbl-Style Mini Progression Stepper Inside Dynamic Island

    private func progressionTaskRow(_ task: TaskItem) -> some View {
        let activeStep = task.currentActiveStep

        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 6) {
                Text(task.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(task.isCompleted ? palette.textCompleted : palette.textPrimary)
                    .lineLimit(1)

                Spacer(minLength: 4)

                Text("\(task.completedStepCount)/\(task.steps.count)")
                    .font(TaskatyTypography.numericSmall)
                    .foregroundStyle(palette.textSecondary)
            }

            HStack(spacing: 0) {
                ForEach(Array(task.steps.enumerated()), id: \.element.id) { index, step in
                    let isDone = step.isCompleted
                    let isCurrent = !isDone && activeStep?.id == step.id
                    let dotFill: Color = isDone
                        ? palette.lightCore
                        : (isCurrent ? palette.interactiveHover : palette.interactive)

                    Button {
                        onTaskInteraction()
                        withAnimation(TaskatyMetrics.springTactile) {
                            store.toggleProgressionStep(taskId: task.id, stepId: step.id)
                        }
                    } label: {
                        ZStack {
                            if isCurrent && palette.isDark {
                                Circle()
                                    .fill(palette.lightBloom.opacity(0.28))
                                    .frame(width: 24, height: 24)
                                    .blur(radius: 3)
                            }

                            Circle()
                                .fill(dotFill)
                                .frame(width: 22, height: 22)
                                .overlay {
                                    Circle()
                                        .strokeBorder(
                                            isDone
                                                ? Color.clear
                                                : (isCurrent ? palette.lightCore.opacity(0.85) : palette.hairlineStrong),
                                            lineWidth: isCurrent ? 1.5 : 1
                                        )
                                }

                            if isDone {
                                Image(systemName: step.iconName ?? "checkmark")
                                    .font(.system(size: 9.5, weight: .bold))
                                    .foregroundStyle(palette.isDark ? Color(hex: 0x0E0E10) : Color(hex: 0xFDFBF7))
                            } else {
                                Image(systemName: step.iconName ?? "circle.fill")
                                    .font(.system(size: step.iconName == nil ? 5 : 9.5, weight: .medium))
                                    .foregroundStyle(isCurrent ? palette.textPrimary : palette.textTertiary)
                            }
                        }
                        .frame(width: 28, height: 28)
                        .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help(step.title)
                    .accessibilityLabel("Step \(index + 1): \(step.title)")
                    .accessibilityValue(isDone ? "Completed" : (isCurrent ? "Current step" : "Pending"))

                    if index < task.steps.count - 1 {
                        let nextIsDone = task.steps[index + 1].isCompleted
                        let barProgress: CGFloat = isDone ? (nextIsDone ? 1.0 : 0.55) : 0.0

                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule(style: .continuous)
                                    .fill(palette.ringTrack)
                                    .frame(height: 3.5)

                                if barProgress > 0 {
                                    Capsule(style: .continuous)
                                        .fill(palette.ringActive)
                                        .frame(width: max(4, geo.size.width * barProgress), height: 3.5)
                                        .shadow(
                                            color: palette.isDark ? palette.ringBloom.opacity(0.45) : .clear,
                                            radius: 2
                                        )
                                }
                            }
                            .frame(maxHeight: .infinity, alignment: .center)
                        }
                        .frame(height: 28)
                        .padding(.horizontal, 2)
                    }
                }
            }

            HStack(spacing: 4) {
                if let activeStep {
                    Text("Next:")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(palette.textTertiary)
                    Text(activeStep.title)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(palette.textSecondary)
                        .lineLimit(1)
                } else {
                    Text("All steps completed")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(palette.textSecondary)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .background {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(palette.isDark ? Color.white.opacity(0.04) : Color.black.opacity(0.035))
                .overlay {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(palette.hairline, lineWidth: 0.75)
                }
        }
    }

    // MARK: - Inline Quick-Add Field (Predictive Ghost Completion + Tab Accept)

    private var activeQuickAddPrediction: TaskTitlePrediction? {
        if dismissedPredictionDraft == quickAddText {
            return nil
        }
        return store.predictTaskTitle(for: quickAddText)
    }

    private var inlineQuickAddBar: some View {
        let trimmed = quickAddText.trimmingCharacters(in: .whitespacesAndNewlines)
        let prediction = activeQuickAddPrediction
        let textNSColor = palette.isDark
            ? NSColor(srgbRed: 0.96, green: 0.96, blue: 0.97, alpha: 1.0)
            : NSColor(srgbRed: 0.11, green: 0.10, blue: 0.09, alpha: 1.0)
        let placeholderNSColor = palette.isDark
            ? NSColor(srgbRed: 0.55, green: 0.55, blue: 0.58, alpha: 0.85)
            : NSColor(srgbRed: 0.44, green: 0.41, blue: 0.38, alpha: 0.80)
        let ghostNSColor = palette.isDark
            ? NSColor(srgbRed: 0.96, green: 0.96, blue: 0.97, alpha: 0.34)
            : NSColor(srgbRed: 0.11, green: 0.10, blue: 0.09, alpha: 0.34)

        return HStack(spacing: 8) {
            PredictiveTaskTextField(
                text: $quickAddText,
                placeholder: "New task for today...",
                prediction: prediction,
                font: NSFont.systemFont(ofSize: 13.5, weight: .regular),
                textColor: textNSColor,
                placeholderColor: placeholderNSColor,
                ghostColor: ghostNSColor,
                isFocused: $isQuickAddFocused,
                onSubmit: {
                    submitCurrentDraft()
                },
                onAcceptPrediction: { accepted in
                    quickAddText = accepted.canonicalTitle
                    dismissedPredictionDraft = nil
                },
                onDismissPrediction: {
                    dismissedPredictionDraft = quickAddText
                },
                onEscape: {
                    onSetQuickAddVisible(false)
                }
            )
            .frame(height: 22)

            if let prediction {
                Button {
                    quickAddText = prediction.canonicalTitle
                    dismissedPredictionDraft = nil
                    isQuickAddFocused = true
                } label: {
                    KeycapBadge("Tab", palette: palette)
                }
                .buttonStyle(.plain)
                .help("Accept \"\(prediction.canonicalTitle)\" (Tab)")
                .transition(.opacity.combined(with: .scale(scale: 0.92)))
            }

            Button {
                submitCurrentDraft()
            } label: {
                Image(systemName: "arrow.up")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(palette.isDark ? Color(hex: 0x0E0E10) : Color(hex: 0xFDFBF7))
                    .frame(width: 22, height: 22)
                    .background {
                        Circle()
                            .fill(trimmed.isEmpty ? palette.textTertiary : palette.textPrimary)
                    }
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .disabled(trimmed.isEmpty)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 7)
        .background {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(palette.interactive)
                .overlay {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(palette.hairlineStrong, lineWidth: 0.9)
                }
        }
        .animation(TaskatyMetrics.easeHover, value: prediction != nil)
    }

    private func submitCurrentDraft() {
        let submitted = quickAddText
        quickAddText = ""
        dismissedPredictionDraft = nil
        onSubmitQuickAdd(submitted)
    }

    // MARK: - Footer Row (Spacious Circular "+" Button Inspired by step_12_shot_1.png)

    private var footerRow: some View {
        HStack(alignment: .center) {
            Spacer()

            Button {
                onTaskInteraction()
                onSetQuickAddVisible(!showsQuickAdd)
            } label: {
                Image(systemName: showsQuickAdd ? "xmark" : "plus")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(palette.textPrimary)
                    .frame(width: 34, height: 34)
                    .background {
                        Circle()
                            .fill(palette.isDark ? Color(hex: 0x1D1D22) : Color(hex: 0xF5F1E9))
                    }
                    .overlay {
                        Circle()
                            .strokeBorder(palette.hairlineStrong, lineWidth: 1)
                    }
                    .shadow(
                        color: Color.black.opacity(palette.isDark ? 0.35 : 0.08),
                        radius: 4,
                        x: 0,
                        y: 2
                    )
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help(showsQuickAdd ? "Cancel quick add" : "Add task for today")
            .accessibilityLabel(showsQuickAdd ? "Cancel new task" : "Add new task for today")
        }
        .padding(.top, 2)
    }
}
