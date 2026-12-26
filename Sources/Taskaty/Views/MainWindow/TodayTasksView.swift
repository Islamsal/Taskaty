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
    @Environment(\.taskatyLanguage) private var language

    public let store: TaskStore
    @Binding public var pendingFocusComposer: Bool
    public let onComposerFocusChanged: (Bool) -> Void
    public let onOpenProfile: () -> Void
    public let forceAvatarOpenForSnapshot: Bool
    public let forceAvatarPlusHoverForSnapshot: Bool
    public let forceAvatarInviteCardForSnapshot: Bool

    @ViewState private var newTaskTitle = ""
    @ViewState private var createAsProgression = false
    @ViewState private var createAs24Hours = false
    @ViewState private var isArchivedExpanded = false
    @ViewState private var hoveredStarter: StarterIntent?
    @ViewState private var isComposerFocused = false
    @ViewState private var isComposerComposing = false
    @ViewState private var dismissedPredictionKey: String?
    @ViewState private var isRolloverExpanded = false
    @ViewState private var isCarryingOver = false
    @ViewState private var celebrationToken = 0
    @ViewState private var wasAllCompleted = false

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
        onComposerFocusChanged: @escaping (Bool) -> Void = { _ in },
        onOpenProfile: @escaping () -> Void = {},
        forceAvatarOpenForSnapshot: Bool = false,
        forceAvatarPlusHoverForSnapshot: Bool = false,
        forceAvatarInviteCardForSnapshot: Bool = false
    ) {
        self.store = store
        self._pendingFocusComposer = pendingFocusComposer
        self.onComposerFocusChanged = onComposerFocusChanged
        self.onOpenProfile = onOpenProfile
        self.forceAvatarOpenForSnapshot = forceAvatarOpenForSnapshot
        self.forceAvatarPlusHoverForSnapshot = forceAvatarPlusHoverForSnapshot
        self.forceAvatarInviteCardForSnapshot = forceAvatarInviteCardForSnapshot
    }

    private var l10n: TaskatyL10n { TaskatyL10n(language) }

    private var isEmpty: Bool {
        store.activeTasks.isEmpty
    }

    private var greetingText: String {
        let hour = Calendar.current.component(.hour, from: store.lastSweepDate)
        return l10n.greeting(hour: hour, name: store.effectiveDisplayName)
    }

    public var body: some View {
        VStack(spacing: 0) {
            // Top-center frameless circular avatar (slightly lowered, zero "Tasks for Today" header or divider)
            AvatarOrbitHeaderView(
                store: store,
                onOpenProfile: onOpenProfile,
                forceOpenForSnapshot: forceAvatarOpenForSnapshot,
                forcePlusHoverForSnapshot: forceAvatarPlusHoverForSnapshot,
                forceInviteCardForSnapshot: forceAvatarInviteCardForSnapshot
            )
            .padding(.top, 30)
            .padding(.bottom, 6)
            .frame(maxWidth: .infinity, alignment: .center)
            .zIndex(20)

            GeometryReader { geo in
                let centeredPadding = max(18, (geo.size.height - 320) * 0.34)

                ScrollView {
                    VStack(alignment: .center, spacing: 0) {
                        // Top breathing spacer glides smoothly between optical center and top flow
                        Color.clear
                            .frame(height: isEmpty ? centeredPadding : 18)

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

                            // Morning Rollover Grace Pill (shown only when yesterday has unfinished This Day tasks)
                            if !store.yesterdayUnfinishedTasks.isEmpty {
                                morningRolloverPill
                                    .transition(.opacity.combined(with: .move(edge: .top)))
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
                .scrollClipDisabled()
            }
            .animation(layoutTransition, value: isEmpty)
        }
        .onAppear {
            wasAllCompleted = isAllTasksCompleted
            consumePendingComposerFocusIfNeeded()
        }
        .onChange(of: store.completedTaskCount) { oldCount, newCount in
            let nowAllDone = isAllTasksCompleted
            // Only celebrate when the user actively completes the last remaining task (never on delete/expire!)
            if newCount > oldCount && nowAllDone && !wasAllCompleted {
                celebrationToken += 1
            }
            wasAllCompleted = nowAllDone
        }
        .onChange(of: store.totalTaskCount) { _, _ in
            // Sync completion baseline silently without celebrating deletion/expiration
            wasAllCompleted = isAllTasksCompleted
        }
        .onChange(of: store.yesterdayUnfinishedTasks.isEmpty) { _, empty in
            if empty {
                isRolloverExpanded = false
                isCarryingOver = false
            }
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

    private var isAllTasksCompleted: Bool {
        store.totalTaskCount > 0 && store.completedTaskCount == store.totalTaskCount
    }

    private var activePrediction: TaskTitlePrediction? {
        guard !isComposerComposing,
              !newTaskTitle.isEmpty,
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

    // (Top headerBar removed per minimal top-center avatar design)

    // MARK: - Zen Greeting + Day-Horizon Ambient Line

    private var zenHeaderSection: some View {
        let clampedProgress = CGFloat(min(max(store.dayProgress, 0.02), 0.98))
        let lineWidth: CGFloat = 240

        return VStack(spacing: 0) {
            Text(greetingText)
                .font(TaskatyTypography.editorialGreeting(serif: store.settings.editorialSerifEnabled))
                .tracking(store.settings.editorialSerifEnabled ? -0.25 : -0.45)
                .foregroundStyle(palette.textPrimary)
                .lineLimit(1)
                .truncationMode(.tail)
                .padding(.bottom, 6)

            Text(l10n.emptySubtitle)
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
        .help(l10n.timeUntilMidnightHelp(store.formattedTimeUntilMidnight))
    }

    // MARK: - Morning Rollover Grace Pill

    private var morningRolloverPill: some View {
        let unfinished = store.yesterdayUnfinishedTasks

        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Button {
                    withAnimation(TaskatyMetrics.springSnappy) {
                        isRolloverExpanded.toggle()
                    }
                } label: {
                    HStack(spacing: 10) {
                        ZStack {
                            Circle()
                                .fill(palette.activeNavTint)
                                .frame(width: 26, height: 26)
                            Image(systemName: "sunrise")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(palette.lightCore)
                        }

                        VStack(alignment: .leading, spacing: 1) {
                            HStack(spacing: 5) {
                                Text(l10n.unfinishedFromYesterday(unfinished.count))
                                    .font(TaskatyTypography.stepTitle.weight(.medium))
                                    .foregroundStyle(palette.textPrimary)
                                    .lineLimit(1)

                                Image(systemName: isRolloverExpanded ? "chevron.up" : "chevron.down")
                                    .font(.system(size: 8.5, weight: .semibold))
                                    .foregroundStyle(palette.textTertiary)
                            }

                            Text(l10n.rolloverSubtitle)
                                .font(TaskatyTypography.micro)
                                .foregroundStyle(palette.textTertiary)
                                .lineLimit(1)
                        }

                        Spacer(minLength: 8)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                HStack(spacing: 6) {
                    Button {
                        withAnimation(TaskatyMetrics.springSnappy) {
                            isRolloverExpanded = false
                            store.dismissRolloverBanner()
                        }
                    } label: {
                        Text(l10n.dismissRollover)
                            .font(TaskatyTypography.micro.weight(.medium))
                            .foregroundStyle(palette.textSecondary)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .padding(.horizontal, 9)
                            .frame(height: 26)
                            .background {
                                RoundedRectangle(cornerRadius: TaskatyMetrics.radiusPill, style: .continuous)
                                    .fill(palette.interactive.opacity(0.65))
                            }
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    Button {
                        guard !isCarryingOver, !unfinished.isEmpty else { return }
                        isCarryingOver = true
                        withAnimation(layoutTransition) {
                            isRolloverExpanded = false
                            store.carryOverYesterdayTasks()
                        }
                        isCarryingOver = false
                    } label: {
                        Text(l10n.carryIntoToday)
                            .font(TaskatyTypography.micro.weight(.semibold))
                            .foregroundStyle(palette.checkGlyphChecked)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .padding(.horizontal, 11)
                            .frame(height: 26)
                            .background {
                                RoundedRectangle(cornerRadius: TaskatyMetrics.radiusPill, style: .continuous)
                                    .fill(palette.checkFillChecked)
                            }
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(isCarryingOver)
                }
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 10)

            if isRolloverExpanded {
                VStack(alignment: .leading, spacing: 2) {
                    Rectangle()
                        .fill(palette.hairline)
                        .frame(height: 1)
                        .padding(.horizontal, 13)
                        .padding(.bottom, 4)

                    ScrollView(.vertical, showsIndicators: unfinished.count > 6) {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(unfinished) { item in
                                HStack(spacing: 9) {
                                    Circle()
                                        .strokeBorder(palette.textTertiary.opacity(0.55), lineWidth: 1.2)
                                        .frame(width: 12, height: 12)

                                    Text(item.title)
                                        .font(TaskatyTypography.caption)
                                        .foregroundStyle(palette.textSecondary)
                                        .lineLimit(1)

                                    Spacer(minLength: 8)

                                    Button {
                                        withAnimation(layoutTransition) {
                                            store.carryOverYesterdayTasks(taskIds: [item.id])
                                        }
                                    } label: {
                                        Image(systemName: "plus")
                                            .font(.system(size: 10, weight: .semibold))
                                            .foregroundStyle(palette.textSecondary)
                                            .frame(width: 22, height: 22)
                                            .background(Circle().fill(palette.interactive.opacity(0.7)))
                                            .contentShape(Circle())
                                    }
                                    .buttonStyle(.plain)
                                    .help(l10n.carryIntoToday)
                                }
                                .padding(.horizontal, 15)
                                .padding(.vertical, 5)
                            }
                        }
                    }
                    .frame(maxHeight: min(CGFloat(unfinished.count) * 34, 220))
                }
                .padding(.bottom, 8)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .smokedGlassSurface(cornerRadius: TaskatyMetrics.radiusPanel, elevated: false)
        .overlay {
            RoundedRectangle(cornerRadius: TaskatyMetrics.radiusPanel, style: .continuous)
                .strokeBorder(palette.hairlineStrong.opacity(0.65), lineWidth: 0.75)
                .allowsHitTesting(false)
        }
    }

    // MARK: - Persistent Today's Tasks Container inside PerimeterProgressRing

    private var todayContainerWithPerimeterRing: some View {
        PerimeterProgressRing(
            progress: store.dayProgress,
            cornerRadius: TaskatyMetrics.radiusCard + 4,
            lineWidth: 3.25,
            ringPadding: 6,
            showsLeadingTip: true,
            showsGlow: true,
            celebrationToken: celebrationToken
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
        .help(l10n.timeUntilMidnightHelp(store.formattedTimeUntilMidnight))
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
                isComposing: $isComposerComposing,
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
            .onChange(of: newTaskTitle) { _, newValue in
                let stripped = TaskTextSanitizer.stripControlAndBiDi(
                    newValue,
                    maxLength: TaskTextSanitizer.maxTaskTitleLength
                )
                if stripped != newValue {
                    newTaskTitle = stripped
                }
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
                        Text(l10n.isArabic ? "24 س" : "24h")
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
                        Text(l10n.progressionBadge)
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
            return l10n.isArabic ? "أضف مهمة متتابعة…" : "Add a progression task…"
        }
        if createAs24Hours {
            return l10n.isArabic ? "أضف مهمة لمدة 24 ساعة…" : "Add a 24-hour task…"
        }
        return l10n.addTaskPlaceholder
    }

    // MARK: - 3 Restrained Starter Intent Cards (First Launch Only)

    private var starterIntentsRow: some View {
        HStack(spacing: 8) {
            starterChip(
                id: .priority,
                icon: "plus.circle",
                title: l10n.starterPriorityTitle,
                subtitle: l10n.starterPrioritySub
            ) {
                createAsProgression = false
                createAs24Hours = false
                isComposerFocused = true
            }

            starterChip(
                id: .progression,
                icon: "point.topleft.down.to.point.bottomright.curvepath",
                title: l10n.starterProgressionTitle,
                subtitle: l10n.starterProgressionSub
            ) {
                withAnimation(layoutTransition) {
                    _ = store.addTask(
                        title: l10n.isArabic ? "هدف مرحلي" : "Focus milestone",
                        period: .thisDay,
                        isProgression: true,
                        steps: l10n.isArabic
                            ? ["تحديد الهدف", "تنفيذ الجزء الأساسي", "المراجعة والإنهاء"]
                            : [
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
                title: l10n.starter24hTitle,
                subtitle: l10n.starter24hSub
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
                    Text(l10n.progressions)
                        .taskatySectionLabel(palette: palette)
                        .padding(.horizontal, 4)

                    ForEach(store.progressionTasks) { task in
                        ProgressionCardView(task: task, store: store)
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                }
            }

            if isAllTasksCompleted {
                HStack(spacing: 6) {
                    Circle()
                        .fill(palette.lightCore.opacity(0.85))
                        .frame(width: 4.5, height: 4.5)
                    Text(l10n.allClearQuietBanner)
                        .font(TaskatyTypography.micro)
                        .foregroundStyle(palette.textTertiary)
                }
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.top, 4)
                .transition(.opacity)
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
                    Image(systemName: isArchivedExpanded ? "chevron.down" : "chevron.forward")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(palette.textTertiary)

                    Text(l10n.archived)
                        .taskatySectionLabel(palette: palette)

                    Text("\(store.archivedTasks.count)")
                        .font(TaskatyTypography.numericSmall)
                        .foregroundStyle(palette.textTertiary)

                    Spacer()

                    if isArchivedExpanded {
                        Button(l10n.isArabic ? "مسح" : "Clear") {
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

                            Button(l10n.isArabic ? "استعادة" : "Restore") {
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
        let sanitized = TaskTextSanitizer.sanitizeTitle(newTaskTitle)
        guard !sanitized.isEmpty else { return }

        let targetPeriod: TaskPeriod = createAs24Hours ? .twentyFourHours : .thisDay
        let asProgression = createAsProgression

        withAnimation(layoutTransition) {
            _ = store.addTask(
                title: sanitized,
                period: targetPeriod,
                isProgression: asProgression
            )
        }
        newTaskTitle = ""
        dismissedPredictionKey = nil
        isComposerFocused = true
    }
}
