import Observation
import SwiftUI
import TaskatyCore

/// Lightweight observable bridge owned by `DynamicIslandController` so `NSHostingView.rootView`
/// is allocated **once** and never thrashed on 1-second focus ticks or mouse movement.
@MainActor
@Observable
public final class DynamicIslandBridge {
    public var geometry: NotchGeometry
    public var isExpanded: Bool = false
    public var isHoveringCollapsed: Bool = false
    public var showsQuickAdd: Bool = false
    public var isRingHovered: Bool = false
    public var showsTimerLens: Bool = false

    public init(geometry: NotchGeometry) {
        self.geometry = geometry
    }
}

/// Reports the exact rendered height of the floating Dynamic Island card so the host `NSPanel`
/// always sizes tightly around it with generous shadow/glow clearance and ZERO bottom clipping.
private struct DynamicIslandCardHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

/// Reports the exact `PerimeterProgressRing` frame inside the panel's top-left-origin coordinate
/// space so AppKit `.activeAlways` tracking can hit-test the ring border with pixel precision.
private struct DynamicIslandRingFrameKey: PreferenceKey {
    static let defaultValue: CGRect = .zero
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        let candidate = nextValue()
        if candidate.width > 1 && candidate.height > 1 {
            value = candidate
        }
    }
}

/// Collapsed & expanded SwiftUI surface rendered inside the transparent floating `DynamicIslandPanel`.
public struct DynamicIslandCardView: View {
    public let store: TaskStore
    private let bridge: DynamicIslandBridge?
    private let staticGeometry: NotchGeometry
    private let staticIsExpanded: Bool
    private let staticIsHoveringCollapsed: Bool
    private let staticShowsQuickAdd: Bool
    private let staticIsRingHovered: Bool
    private let staticShowsTimerLens: Bool

    public let onToggleExpand: () -> Void
    public let onOpenMainWindow: () -> Void
    public let onSetQuickAddVisible: (Bool) -> Void
    public let onSubmitQuickAdd: (String) -> Void
    public let onTaskInteraction: () -> Void
    public let onMeasuredHeightChange: (CGFloat) -> Void
    public let onRingFrameChange: (CGRect) -> Void
    public let onSetTimerLensVisible: (Bool) -> Void
    public let forceExpandForSnapshot: Bool
    public let forceRingHoverForSnapshot: Bool

    @ViewState private var quickAddText: String
    @ViewState private var isQuickAddFocused: Bool = false
    @ViewState private var dismissedPredictionDraft: String?
    @ViewState private var selectedTimerSlotIndex: Int = 0
    @ViewState private var quickAddFocusTask: Task<Void, Never>? = nil

    /// Live controller-backed initializer (zero `rootView` replacement).
    public init(
        store: TaskStore,
        bridge: DynamicIslandBridge,
        onToggleExpand: @escaping () -> Void = {},
        onOpenMainWindow: @escaping () -> Void = {},
        onSetQuickAddVisible: @escaping (Bool) -> Void = { _ in },
        onSubmitQuickAdd: @escaping (String) -> Void = { _ in },
        onTaskInteraction: @escaping () -> Void = {},
        onMeasuredHeightChange: @escaping (CGFloat) -> Void = { _ in },
        onRingFrameChange: @escaping (CGRect) -> Void = { _ in },
        onSetTimerLensVisible: @escaping (Bool) -> Void = { _ in }
    ) {
        self.store = store
        self.bridge = bridge
        self.staticGeometry = bridge.geometry
        self.staticIsExpanded = bridge.isExpanded
        self.staticIsHoveringCollapsed = bridge.isHoveringCollapsed
        self.staticShowsQuickAdd = bridge.showsQuickAdd
        self.staticIsRingHovered = bridge.isRingHovered
        self.staticShowsTimerLens = bridge.showsTimerLens
        self.onToggleExpand = onToggleExpand
        self.onOpenMainWindow = onOpenMainWindow
        self.onSetQuickAddVisible = onSetQuickAddVisible
        self.onSubmitQuickAdd = onSubmitQuickAdd
        self.onTaskInteraction = onTaskInteraction
        self.onMeasuredHeightChange = onMeasuredHeightChange
        self.onRingFrameChange = onRingFrameChange
        self.onSetTimerLensVisible = onSetTimerLensVisible
        self.forceExpandForSnapshot = false
        self.forceRingHoverForSnapshot = false
        self._quickAddText = State(initialValue: "")
    }

    /// Snapshot / static initializer preserving full backward compatibility.
    public init(
        store: TaskStore,
        geometry: NotchGeometry,
        isExpanded: Bool,
        isHoveringCollapsed: Bool = false,
        showsQuickAdd: Bool,
        isRingHovered: Bool = false,
        showsTimerLens: Bool = false,
        initialQuickAddText: String = "",
        initialShowsTimerLens: Bool = false,
        onToggleExpand: @escaping () -> Void = {},
        onOpenMainWindow: @escaping () -> Void = {},
        onSetQuickAddVisible: @escaping (Bool) -> Void = { _ in },
        onSubmitQuickAdd: @escaping (String) -> Void = { _ in },
        onTaskInteraction: @escaping () -> Void = {},
        onMeasuredHeightChange: @escaping (CGFloat) -> Void = { _ in },
        onRingFrameChange: @escaping (CGRect) -> Void = { _ in },
        onSetTimerLensVisible: @escaping (Bool) -> Void = { _ in },
        forceExpandForSnapshot: Bool = false,
        forceRingHoverForSnapshot: Bool = false
    ) {
        self.store = store
        self.bridge = nil
        self.staticGeometry = geometry
        self.staticIsExpanded = isExpanded
        self.staticIsHoveringCollapsed = isHoveringCollapsed
        self.staticShowsQuickAdd = showsQuickAdd
        self.staticIsRingHovered = isRingHovered
        self.staticShowsTimerLens = forceExpandForSnapshot ? (initialShowsTimerLens || showsTimerLens) : showsTimerLens
        self.onToggleExpand = onToggleExpand
        self.onOpenMainWindow = onOpenMainWindow
        self.onSetQuickAddVisible = onSetQuickAddVisible
        self.onSubmitQuickAdd = onSubmitQuickAdd
        self.onTaskInteraction = onTaskInteraction
        self.onMeasuredHeightChange = onMeasuredHeightChange
        self.onRingFrameChange = onRingFrameChange
        self.onSetTimerLensVisible = onSetTimerLensVisible
        self.forceExpandForSnapshot = forceExpandForSnapshot
        self.forceRingHoverForSnapshot = forceRingHoverForSnapshot
        self._quickAddText = State(initialValue: initialQuickAddText)
    }

    // MARK: - Live State Accessors

    private var geometry: NotchGeometry { bridge?.geometry ?? staticGeometry }
    private var isExpanded: Bool { bridge?.isExpanded ?? staticIsExpanded }
    private var isHoveringCollapsed: Bool { bridge?.isHoveringCollapsed ?? staticIsHoveringCollapsed }
    private var showsQuickAdd: Bool { bridge?.showsQuickAdd ?? staticShowsQuickAdd }
    private var isRingHovered: Bool { bridge?.isRingHovered ?? staticIsRingHovered }
    private var showsTimerLens: Bool { bridge?.showsTimerLens ?? staticShowsTimerLens }

    private var palette: TaskatyPalette {
        TaskatyPalette.resolve(from: store.settings)
    }

    private var l10n: TaskatyL10n {
        TaskatyL10n(store.settings.language)
    }

    private var effectivelyExpanded: Bool {
        forceExpandForSnapshot || isExpanded
    }

    /// Fallback task-list content height estimate (used both for layout cap & scrolling decision).
    private static func estimatedTaskRowsHeight(for store: TaskStore) -> CGFloat {
        if store.activeTasks.isEmpty {
            return 52
        }
        var sum: CGFloat = 0
        for task in store.activeTasks {
            sum += (task.isProgression && !task.steps.isEmpty) ? 108 : 42
        }
        return sum
    }

    /// Fallback height estimate before the first layout measurement pass reports exact height.
    public static func estimatedCardHeight(
        for store: TaskStore,
        showsQuickAdd: Bool
    ) -> CGFloat {
        let headerAndFooter: CGFloat = 104
        let preMidnightHeight: CGFloat = store.activePreMidnightPrompt != nil ? 76 : 0
        let focusPulseHeight: CGFloat = store.activeFocusSession != nil ? 48 : 0
        let quickAddHeight: CGFloat = showsQuickAdd ? 52 : 0
        let taskRowsHeight = min(estimatedTaskRowsHeight(for: store), 286)

        return headerAndFooter + preMidnightHeight + focusPulseHeight + quickAddHeight + taskRowsHeight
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
        let effectiveWidth = geometry.effectiveCardWidth
        let effectiveGutter = geometry.effectiveHorizontalGutter

        return ZStack(alignment: .top) {
            if effectivelyExpanded {
                VStack(spacing: 0) {
                    // Invisible hover bridge spanning the hardware camera pill & tiny gap.
                    Color.clear
                        .frame(width: effectiveWidth, height: geometry.topBridgeHeight)
                        .allowsHitTesting(false)

                    floatingExpandedCard
                        .frame(width: effectiveWidth)
                        .background {
                            GeometryReader { proxy in
                                Color.clear
                                    .preference(
                                        key: DynamicIslandCardHeightKey.self,
                                        value: proxy.size.height
                                    )
                                    .preference(
                                        key: DynamicIslandRingFrameKey.self,
                                        value: proxy.frame(in: .named("DynamicIslandPanelSpace"))
                                    )
                            }
                        }

                    // Bottom transparent shadow gutter ensuring 100% of ring glow & shadow stay unclipped.
                    Color.clear
                        .frame(height: geometry.bottomShadowGutter)
                        .allowsHitTesting(false)
                }
                .padding(.horizontal, effectiveGutter)
                .frame(maxWidth: .infinity, alignment: .top)
                .transition(
                    .opacity
                        .combined(with: .scale(scale: 0.95, anchor: .top))
                        .combined(with: .offset(y: -6))
                )
            } else {
                collapsedTrigger
                    .transition(.opacity)
            }
        }
        .animation(TaskatyMetrics.springSnappy, value: effectivelyExpanded)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .coordinateSpace(name: "DynamicIslandPanelSpace")
        .onPreferenceChange(DynamicIslandCardHeightKey.self) { height in
            if height > 20 {
                onMeasuredHeightChange(height)
            }
        }
        .onPreferenceChange(DynamicIslandRingFrameKey.self) { frame in
            if frame.width > 20 && frame.height > 20 {
                onRingFrameChange(frame)
            }
        }
        .taskatyPalette(palette)
        .taskatyLanguage(store.settings.language)
        .environment(\.colorScheme, palette.colorScheme)
        .onChange(of: showsQuickAdd) { _, visible in
            quickAddFocusTask?.cancel()
            quickAddFocusTask = nil
            if visible {
                quickAddFocusTask = Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 60_000_000)
                    guard !Task.isCancelled, self.showsQuickAdd else { return }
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
        .onChange(of: isExpanded) { _, expanded in
            if !expanded && !forceExpandForSnapshot {
                quickAddFocusTask?.cancel()
                quickAddFocusTask = nil
                selectedTimerSlotIndex = 0
            }
        }
        .onChange(of: showsTimerLens) { _, visible in
            if !visible {
                selectedTimerSlotIndex = 0
            }
        }
        .onDisappear {
            quickAddFocusTask?.cancel()
            quickAddFocusTask = nil
        }
    }

    // MARK: - Collapsed State (Generous Invisible Trigger + Whisper Dot Below Hardware Cutout)

    private var collapsedTrigger: some View {
        let incompleteCount = store.incompleteTasks.count
        let isFocusing = (store.activeFocusSession.map { !$0.isPaused }) ?? false
        let showDot = incompleteCount > 0 || isFocusing || isHoveringCollapsed
        let dotDiameter: CGFloat = isHoveringCollapsed ? 5.5 : (isFocusing ? 5.0 : 4.5)
        let dotOpacity: Double = isHoveringCollapsed
            ? 0.95
            : (isFocusing ? 0.92 : (incompleteCount > 0 ? 0.56 : 0.0))

        return Button {
            onToggleExpand()
        } label: {
            ZStack(alignment: .top) {
                Color.clear
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())

                if geometry.hasHardwareCutout {
                    if showDot {
                        Circle()
                            .fill(
                                isFocusing
                                    ? palette.lightCore.opacity(dotOpacity)
                                    : (incompleteCount > 0
                                        ? palette.lightEmitter.opacity(dotOpacity)
                                        : Color.white.opacity(dotOpacity))
                            )
                            .frame(width: dotDiameter, height: dotDiameter)
                            .shadow(
                                color: (isFocusing || incompleteCount > 0)
                                    ? palette.lightBloom.opacity(isHoveringCollapsed ? 0.72 : (isFocusing ? 0.68 : 0.42))
                                    : .clear,
                                radius: isHoveringCollapsed ? 4 : (isFocusing ? 3.5 : 2.5)
                            )
                            .padding(.top, geometry.safeAreaTop + 3)
                            .transition(.opacity.combined(with: .scale(scale: 0.6)))
                    }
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
                                    .fill(isFocusing ? palette.lightCore : (incompleteCount > 0 ? palette.lightEmitter : Color.white.opacity(0.45)))
                                    .frame(width: 5, height: 5)
                                if incompleteCount > 0 {
                                    Text("\(incompleteCount)")
                                        .font(.system(size: 10.5, weight: .semibold, design: .rounded).monospacedDigit())
                                        .foregroundStyle(Color.white.opacity(0.88))
                                }
                            }
                        }
                        .padding(.top, 6)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(TaskatyMetrics.easeHover, value: isHoveringCollapsed)
        .animation(TaskatyMetrics.easeHover, value: showDot)
        .animation(TaskatyMetrics.easeHover, value: isFocusing)
        .accessibilityLabel(l10n.showIsland)
    }

    // MARK: - Floating Expanded Box ("Tasks for Today" + Interactive Perimeter Ring + Single-Slot Cycle Lens)

    private struct TimerSlot: Identifiable, Equatable {
        let id: String
        let eyebrow: String
        let pagerLabel: String
        let remaining: TimeInterval
        let totalHours: Double
        let isFocusSession: Bool
        let subtitleDetail: String
    }

    private func buildTimerSlots(at now: Date) -> [TimerSlot] {
        var slots: [TimerSlot] = []

        // Prepend active Focus session as slot 0 so Timer Lens matches the active perimeter ring!
        if let focus = store.activeFocusSession {
            let trimmed = focus.taskTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            slots.append(
                TimerSlot(
                    id: "focus-\(focus.taskId.uuidString)",
                    eyebrow: l10n.focusPulseLabel.uppercased(),
                    pagerLabel: l10n.isArabic ? "تركيز" : "Focus",
                    remaining: max(0, focus.remainingSeconds),
                    totalHours: max(1.0 / 60.0, focus.durationSeconds / 3600.0),
                    isFocusSession: true,
                    subtitleDetail: trimmed
                )
            )
        }

        let todayRemaining = max(0, DayProgressCalculator.timeUntilMidnight(from: now))
        slots.append(
            TimerSlot(
                id: "today",
                eyebrow: l10n.isArabic ? "اليوم" : "TODAY",
                pagerLabel: l10n.isArabic ? "اليوم" : "Today",
                remaining: todayRemaining,
                totalHours: 24.0,
                isFocusSession: false,
                subtitleDetail: l10n.isArabic ? "ينتهي ١٢:٠٠ ص" : "ends 12:00 AM"
            )
        )

        for task in store.activeTasks where task.period != .thisDay {
            let totalHours: Double
            switch task.period {
            case .twentyFourHours:
                totalHours = 24.0
            case .customHours(let hours):
                totalHours = Double(max(1, hours))
            case .thisDay:
                continue
            }

            let trimmed = task.title.trimmingCharacters(in: .whitespacesAndNewlines)
            let shortWords = trimmed.split(separator: " ").prefix(2).joined(separator: " ")
            let pager = shortWords.count > 12 ? String(shortWords.prefix(11)) + "…" : (shortWords.isEmpty ? task.period.shortLabel : shortWords)

            slots.append(
                TimerSlot(
                    id: task.id.uuidString,
                    eyebrow: l10n.isArabic
                        ? "\(task.period.shortLabel)"
                        : task.period.shortLabel.uppercased() + " TASK",
                    pagerLabel: pager,
                    remaining: max(0, task.remainingTime(at: now)),
                    totalHours: totalHours,
                    isFocusSession: false,
                    subtitleDetail: trimmed
                )
            )
        }
        return slots
    }

    private func formattedHeroDuration(_ interval: TimeInterval, isFocus: Bool = false) -> String {
        let totalSeconds = max(0, Int(interval.rounded(.down)))
        if isFocus {
            let minutes = totalSeconds / 60
            let seconds = totalSeconds % 60
            return String(format: "%02d:%02d", minutes, seconds)
        }
        let hours = totalSeconds / 3600
        let minutes = (totalSeconds % 3600) / 60
        let seconds = totalSeconds % 60
        if l10n.isArabic {
            if hours >= 1 { return "\(hours) س \(minutes) د" }
            if minutes >= 1 { return "\(minutes) د \(String(format: "%02d", seconds)) ث" }
            return "\(seconds) ث"
        }
        if hours >= 1 {
            return "\(hours)h \(minutes)m"
        }
        if minutes >= 1 {
            return String(format: "%dm %02ds", minutes, seconds)
        }
        return "\(seconds)s"
    }

    private func setTimerLensVisible(_ visible: Bool) {
        if visible && showsQuickAdd {
            onSetQuickAddVisible(false)
        }
        if !visible {
            selectedTimerSlotIndex = 0
        }
        onSetTimerLensVisible(visible)
    }

    private var floatingExpandedCard: some View {
        let outerRadius: CGFloat = geometry.bottomCornerRadius
        let outerShape = RoundedRectangle(cornerRadius: outerRadius, style: .continuous)
        let innerShape = RoundedRectangle(cornerRadius: outerRadius - 4, style: .continuous)
        let effectiveRingHover = forceRingHoverForSnapshot || isRingHovered || showsTimerLens
        let activeFocusRunning = (store.activeFocusSession.map { !$0.isPaused }) ?? false
        let ringProgress = store.activeFocusSession?.progress ?? store.dayProgress

        return PerimeterProgressRing(
            progress: ringProgress,
            cornerRadius: outerRadius,
            lineWidth: 2.75,
            ringPadding: 4.5,
            showsLeadingTip: true,
            showsGlow: palette.isDark || effectiveRingHover || activeFocusRunning,
            forceDarkRing: false,
            isHoverHighlighted: effectiveRingHover,
            palette: palette
        ) {
            ZStack {
                VStack(alignment: .leading, spacing: 10) {
                    headerRow

                    if let prompt = store.activePreMidnightPrompt {
                        preMidnightBanner(prompt: prompt)
                    }

                    if let focus = store.activeFocusSession {
                        focusPulseBar(focus)
                            .transition(.opacity.combined(with: .move(edge: .top)))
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
                .blur(radius: showsTimerLens ? 12 : 0)
                .opacity(showsTimerLens ? 0.14 : 1.0)
                .allowsHitTesting(!showsTimerLens)

                if showsTimerLens {
                    timerLensOverlay
                        .transition(.opacity.combined(with: .scale(scale: 0.97)))
                }
            }
            .background {
                innerShape
                    .fill(palette.islandCard)
                    .overlay {
                        innerShape
                            .strokeBorder(
                                palette.isDark
                                    ? Color.white.opacity(0.08)
                                    : Color.black.opacity(0.07),
                                lineWidth: 0.75
                            )
                    }
            }
            .clipShape(innerShape)
        }
        .background {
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
        .animation(TaskatyMetrics.springSnappy, value: showsQuickAdd)
        .animation(TaskatyMetrics.springSnappy, value: showsTimerLens)
        .animation(TaskatyMetrics.springSnappy, value: store.activePreMidnightPrompt != nil)
        .animation(TaskatyMetrics.springSnappy, value: store.activeFocusSession != nil)
    }

    // MARK: - Ambient Focus Pulse Bar (25m)

    private func focusPulseBar(_ focus: ActiveFocusSession) -> some View {
        HStack(spacing: 8) {
            Circle()
                .fill(focus.isPaused ? palette.textTertiary : palette.lightCore)
                .frame(width: 6, height: 6)
                .shadow(
                    color: focus.isPaused ? .clear : palette.lightBloom.opacity(0.75),
                    radius: 3.5
                )

            VStack(alignment: .leading, spacing: 1) {
                Text(l10n.focusPulseLabel)
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(palette.lightCore.opacity(focus.isPaused ? 0.60 : 0.92))
                    .lineLimit(1)

                Text(focus.taskTitle)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(palette.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .frame(minWidth: 0, alignment: .leading)
            .layoutPriority(0)

            Spacer(minLength: 4)

            Text(focus.formattedRemaining)
                .font(.system(size: 13, weight: .semibold, design: .default).monospacedDigit())
                .foregroundStyle(focus.isPaused ? palette.textSecondary : palette.textPrimary)
                .contentTransition(.numericText())
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .layoutPriority(1)

            HStack(spacing: 3) {
                focusControlButton(
                    systemName: focus.isPaused ? "play.fill" : "pause.fill",
                    helpText: focus.isPaused ? l10n.resumeFocus : l10n.pauseFocus
                ) {
                    onTaskInteraction()
                    store.togglePauseFocus()
                }

                focusControlButton(
                    systemName: "arrow.counterclockwise",
                    helpText: l10n.resetFocus
                ) {
                    onTaskInteraction()
                    store.resetFocus()
                }

                focusControlButton(
                    systemName: "xmark",
                    helpText: l10n.stopFocus
                ) {
                    onTaskInteraction()
                    store.stopFocus()
                }
            }
            .fixedSize(horizontal: true, vertical: false)
            .layoutPriority(1)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(palette.activeNavTint)
                .overlay {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .strokeBorder(palette.lightEmitter.opacity(palette.isDark ? 0.24 : 0.28), lineWidth: 0.75)
                }
        }
    }

    private func focusControlButton(
        systemName: String,
        helpText: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(palette.textSecondary)
                .frame(width: 22, height: 22)
                .background {
                    Circle()
                        .fill(palette.interactive.opacity(0.85))
                }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(helpText)
        .accessibilityLabel(helpText)
    }

    // MARK: - Single-Slot Cycle Lens (2C — Pure Air / Zero Clutter)

    @ViewBuilder
    private var timerLensOverlay: some View {
        if forceExpandForSnapshot {
            timerLensContent(at: Date())
        } else {
            TimelineView(.periodic(from: .now, by: 1.0)) { context in
                timerLensContent(at: context.date)
            }
        }
    }

    private func timerLensContent(at now: Date) -> some View {
        let slots = buildTimerSlots(at: now)
        let safeIndex = min(max(selectedTimerSlotIndex, 0), max(0, slots.count - 1))
        let slot = slots[safeIndex]
        let elapsedHours = max(0, min(slot.totalHours, slot.totalHours - (slot.remaining / 3600.0)))
        let subtitle: String
        if slot.isFocusSession {
            let totalMins = Int((slot.totalHours * 60.0).rounded())
            subtitle = l10n.isArabic
                ? "من \(totalMins) د · \(slot.subtitleDetail)"
                : "of \(totalMins)m · \(slot.subtitleDetail)"
        } else {
            subtitle = l10n.isArabic
                ? String(format: "%.1f س من %.0f س · %@", elapsedHours, slot.totalHours, slot.subtitleDetail)
                : String(format: "%.1fh of %.0fh · %@", elapsedHours, slot.totalHours, slot.subtitleDetail)
        }

        return ZStack {
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture {
                    onTaskInteraction()
                    if slots.count > 1 {
                        withAnimation(TaskatyMetrics.springSnappy) {
                            selectedTimerSlotIndex = (safeIndex + 1) % slots.count
                        }
                    } else {
                        setTimerLensVisible(false)
                    }
                }

            VStack(spacing: 0) {
                HStack(alignment: .center) {
                    Spacer(minLength: 28)

                    Text(slot.eyebrow)
                        .font(.system(size: 10.5, weight: .semibold))
                        .tracking(l10n.isArabic ? 0 : 1.3)
                        .foregroundStyle(palette.textTertiary)
                        .lineLimit(1)

                    Spacer()

                    Button {
                        onTaskInteraction()
                        setTimerLensVisible(false)
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(palette.textTertiary)
                            .frame(width: 26, height: 26)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help(l10n.isArabic ? "العودة للمهام" : "Back to tasks")
                    .accessibilityLabel(l10n.isArabic ? "إغلاق المؤقت" : "Close timer lens")
                }
                .padding(.horizontal, 14)
                .padding(.top, 12)

                Spacer(minLength: 16)

                VStack(spacing: 6) {
                    Text(formattedHeroDuration(slot.remaining, isFocus: slot.isFocusSession))
                        .font(.system(size: 42, weight: .semibold, design: .default).monospacedDigit())
                        .tracking(-1.0)
                        .foregroundStyle(palette.textPrimary)
                        .contentTransition(.numericText())

                    Text(subtitle)
                        .font(.system(size: 12, weight: .medium).monospacedDigit())
                        .foregroundStyle(palette.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .padding(.horizontal, 22)
                }
                .allowsHitTesting(false)

                Spacer(minLength: 16)

                if slots.count > 1 {
                    HStack(spacing: 14) {
                        ForEach(Array(slots.enumerated()), id: \.element.id) { idx, item in
                            let isSelected = idx == safeIndex
                            Button {
                                onTaskInteraction()
                                withAnimation(TaskatyMetrics.springSnappy) {
                                    selectedTimerSlotIndex = idx
                                }
                            } label: {
                                HStack(spacing: 5) {
                                    Circle()
                                        .fill(isSelected ? palette.textPrimary : palette.textMuted.opacity(0.65))
                                        .frame(width: 5, height: 5)
                                    Text(item.pagerLabel)
                                        .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                                        .foregroundStyle(isSelected ? palette.textPrimary : palette.textTertiary)
                                        .lineLimit(1)
                                }
                                .padding(.vertical, 4)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 14)
                } else {
                    Color.clear.frame(height: 22)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onExitCommand {
            setTimerLensVisible(false)
        }
    }

    // MARK: - Card Header (Starts Directly With "Tasks for Today")

    private var headerRow: some View {
        HStack(alignment: .center, spacing: 8) {
            Text(l10n.tasksForToday)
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
            .help(l10n.openTaskaty)
            .accessibilityLabel(l10n.openTaskaty)
        }
    }

    // MARK: - Pre-Midnight 3-Hour Warning Banner

    private func preMidnightBanner(prompt: PreMidnightPrompt) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Image(systemName: "moon.stars")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(palette.warning)
                Text(l10n.isArabic
                     ? "متبقي \(prompt.formattedRemaining) حتى منتصف الليل"
                     : "\(prompt.formattedRemaining) until midnight reset")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(palette.textPrimary)
                    .lineLimit(1)
            }

            HStack(spacing: 6) {
                Button {
                    onTaskInteraction()
                    store.switchTaskTo24h(taskId: prompt.taskId)
                } label: {
                    Text(l10n.switchTo24h)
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
                    Text(l10n.keepThisDay)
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
        let rawRowsHeight = Self.estimatedTaskRowsHeight(for: store)
        let needsScroll = !forceExpandForSnapshot && rawRowsHeight > 286

        return Group {
            if store.activeTasks.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(palette.textTertiary)
                    Text(l10n.isArabic
                         ? "لا توجد مهام اليوم. اضغط + للإضافة."
                         : "All clear for today. Tap + to add a task.")
                        .font(TaskatyTypography.caption)
                        .foregroundStyle(palette.textSecondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 12)
            } else if !needsScroll {
                taskRowsStack
            } else {
                ScrollView(.vertical, showsIndicators: true) {
                    taskRowsStack
                        .padding(.bottom, 10)
                }
                .frame(maxHeight: 286)
                .overlay(alignment: .bottom) {
                    LinearGradient(
                        colors: [palette.islandCard.opacity(0), palette.islandCard.opacity(0.92)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: 18)
                    .allowsHitTesting(false)
                }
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
                    Text(l10n.isArabic ? "التالي:" : "Next:")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(palette.textTertiary)
                    Text(activeStep.title)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(palette.textSecondary)
                        .lineLimit(1)
                } else {
                    Text(l10n.isArabic ? "اكتملت جميع الخطوات" : "All steps completed")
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
                placeholder: l10n.addTaskPlaceholder,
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
                    KeycapBadge(l10n.pressTabToAccept, palette: palette)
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

    // MARK: - Footer Row

    private var footerRow: some View {
        HStack(alignment: .center) {
            Spacer()

            Button {
                onTaskInteraction()
                if !showsQuickAdd && showsTimerLens {
                    onSetTimerLensVisible(false)
                }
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
            .help(showsQuickAdd ? l10n.cancel : l10n.newTask)
            .accessibilityLabel(showsQuickAdd ? l10n.cancel : l10n.newTask)
        }
        .padding(.top, 2)
    }
}
