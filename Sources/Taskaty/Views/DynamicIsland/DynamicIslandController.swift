import AppKit
import Observation
import SwiftUI
import TaskatyCore

/// Reason the Dynamic Island expanded, governing auto-dismiss rules.
public enum DynamicIslandExpandReason: Equatable, Sendable {
    case hover
    case tap
    case periodicPeek
    case preMidnightPrompt
    case manualPreview
}

/// Manages the floating `DynamicIslandPanel` using a persistent `@Observable` `DynamicIslandBridge`
/// (zero `NSHostingView.rootView` replacement on focus ticks or pointer movement), flicker-free
/// screen-coordinate hover tracking (ZERO Accessibility permissions required), device-specific
/// cutout profiles, and clean sleep/wake/screen-lock lifecycle handling.
@MainActor
public final class DynamicIslandController {
    private let store: TaskStore
    private let isMainWindowVisible: () -> Bool
    private let onOpenMainWindow: () -> Void

    private var geometry: NotchGeometry
    private let bridge: DynamicIslandBridge
    private var panel: DynamicIslandPanel?
    private var trackingView: DynamicIslandTrackingContainerView?
    private var hostingView: NSHostingView<DynamicIslandCardView>?

    public var isExpanded: Bool { bridge.isExpanded }

    private var isPointerInside: Bool = false
    private var hasPointerEnteredSinceExpand: Bool = false
    private var isDisplaySleepingOrLocked: Bool = false
    private var ringFrameInPanel: CGRect = .zero
    private var expandReason: DynamicIslandExpandReason = .hover
    private var measuredCardHeight: CGFloat = 0
    private weak var previousFrontmostApp: NSRunningApplication?

    nonisolated(unsafe) private var isShuttingDown: Bool = false
    nonisolated(unsafe) private var hoverDwellTimer: Timer?
    nonisolated(unsafe) private var collapseTimer: Timer?
    nonisolated(unsafe) private var panelShrinkTimer: Timer?
    nonisolated(unsafe) private var peekDismissTimer: Timer?
    nonisolated(unsafe) private var periodicPopupTimer: Timer?
    nonisolated(unsafe) private var globalClickMonitor: Any?
    nonisolated(unsafe) private var localClickMonitor: Any?
    nonisolated(unsafe) private var globalMouseMoveMonitor: Any?
    nonisolated(unsafe) private var localMouseMoveMonitor: Any?
    nonisolated(unsafe) private var screenObserver: NSObjectProtocol?
    nonisolated(unsafe) private var defaultObservers: [NSObjectProtocol] = []
    nonisolated(unsafe) private var workspaceObservers: [NSObjectProtocol] = []

    private var lastObservedPopupInterval: Double = -1
    private var lastObservedTaskCount: Int = -1
    private var lastObservedHasPreMidnightPrompt: Bool = false
    private var lastObservedFocusTaskId: UUID? = nil
    private var lastObservedFocusPaused: Bool? = nil
    private var isObservingStore = false

    private let hoverDwellDelay: TimeInterval = 0.10
    private let collapseGraceDelay: TimeInterval = 0.42
    private let panelShrinkDelay: TimeInterval = 0.24
    private let peekDuration: TimeInterval = 8.5

    public init(
        store: TaskStore,
        isMainWindowVisible: @escaping () -> Bool = { false },
        onOpenMainWindow: @escaping () -> Void
    ) {
        self.store = store
        self.isMainWindowVisible = isMainWindowVisible
        self.onOpenMainWindow = onOpenMainWindow
        let initialGeo = NotchGeometry.current()
        self.geometry = initialGeo
        self.bridge = DynamicIslandBridge(geometry: initialGeo)
    }

    deinit {
        isShuttingDown = true
        invalidateAllTimersAndMonitors()
    }

    /// Deterministic teardown called from `applicationWillTerminate`.
    public func prepareForTermination() {
        isShuttingDown = true
        invalidateAllTimersAndMonitors()
        panel?.orderOut(nil)
    }

    nonisolated private func invalidateAllTimersAndMonitors() {
        hoverDwellTimer?.invalidate()
        collapseTimer?.invalidate()
        panelShrinkTimer?.invalidate()
        peekDismissTimer?.invalidate()
        periodicPopupTimer?.invalidate()
        if let monitor = globalClickMonitor { NSEvent.removeMonitor(monitor) }
        if let monitor = localClickMonitor { NSEvent.removeMonitor(monitor) }
        if let monitor = globalMouseMoveMonitor { NSEvent.removeMonitor(monitor) }
        if let monitor = localMouseMoveMonitor { NSEvent.removeMonitor(monitor) }
        if let token = screenObserver { NotificationCenter.default.removeObserver(token) }
        for token in defaultObservers { NotificationCenter.default.removeObserver(token) }
        for token in workspaceObservers { NSWorkspace.shared.notificationCenter.removeObserver(token) }
    }

    // MARK: - Lifecycle

    public func show() {
        guard let currentGeo = NotchGeometry.currentOrNil() else {
            panel?.orderOut(nil)
            return
        }
        geometry = currentGeo
        bridge.geometry = currentGeo

        if panel == nil {
            buildPanel()
            installMouseMoveMonitors()
            installSystemObservers()
            startStoreObservation()
        }

        applyPanelFrame(forExpanded: bridge.isExpanded)
        panel?.orderFrontRegardless()
        reschedulePeriodicPopup()
    }

    public func expand(reason: DynamicIslandExpandReason) {
        guard !isShuttingDown, !isDisplaySleepingOrLocked else { return }
        if panel == nil {
            show()
        }
        guard let currentGeo = NotchGeometry.currentOrNil() else {
            panel?.orderOut(nil)
            return
        }
        geometry = currentGeo
        bridge.geometry = currentGeo

        cancelHoverDwellTimer()
        cancelCollapseTimer()
        cancelPanelShrinkTimer()
        cancelPeekDismissTimer()

        expandReason = reason
        hasPointerEnteredSinceExpand = (reason == .hover)
        bridge.isHoveringCollapsed = false
        bridge.isExpanded = true

        panel?.ignoresMouseEvents = false
        applyPanelFrame(forExpanded: true)
        panel?.orderFrontRegardless()

        if reason == .periodicPeek {
            schedulePeekDismiss()
        }

        if reason == .tap || reason == .periodicPeek || reason == .manualPreview || reason == .preMidnightPrompt {
            installClickDismissMonitors()
        }
    }

    public func collapse() {
        cancelHoverDwellTimer()
        cancelCollapseTimer()
        cancelPeekDismissTimer()
        removeClickDismissMonitors()

        if bridge.showsQuickAdd {
            bridge.showsQuickAdd = false
            relinquishKeyboardFocus()
        }

        measuredCardHeight = 0
        bridge.showsTimerLens = false
        setRingHovered(false)
        ringFrameInPanel = .zero
        hasPointerEnteredSinceExpand = false

        guard bridge.isExpanded else { return }
        bridge.isExpanded = false
        // Immediately let clicks pass through while SwiftUI finishes its 0.24s collapse exit animation.
        panel?.ignoresMouseEvents = true
        schedulePanelShrink()
    }

    public func toggleExpanded() {
        if bridge.isExpanded {
            collapse()
        } else {
            expand(reason: .tap)
        }
    }

    public func previewPeek() {
        expand(reason: .manualPreview)
        schedulePeekDismiss()
    }

    public func reschedulePeriodicPopup() {
        periodicPopupTimer?.invalidate()
        periodicPopupTimer = nil

        let hours = store.settings.islandPopupIntervalHours
        lastObservedPopupInterval = hours
        guard hours > 0, !isDisplaySleepingOrLocked, !isShuttingDown else { return }

        let intervalSeconds = max(60.0, hours * 3600.0)
        let timer = Timer(timeInterval: intervalSeconds, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, !self.isShuttingDown, !self.isDisplaySleepingOrLocked else { return }
                if !self.bridge.isExpanded && !self.bridge.showsQuickAdd {
                    self.expand(reason: .periodicPeek)
                }
            }
        }
        timer.tolerance = min(30.0, intervalSeconds * 0.05)
        RunLoop.main.add(timer, forMode: .common)
        periodicPopupTimer = timer
    }

    // MARK: - Panel Setup (Single Root View Allocation)

    private func buildPanel() {
        let initialFrame = geometry.collapsedFrame
        let panel = DynamicIslandPanel(contentRect: initialFrame)

        let tracking = DynamicIslandTrackingContainerView(
            frame: NSRect(origin: .zero, size: initialFrame.size)
        )
        tracking.autoresizingMask = [.width, .height]
        tracking.isCardExpanded = { [weak self] in
            self?.bridge.isExpanded ?? false
        }
        tracking.shouldInterceptCollapsedClick = { [weak self] topLeft in
            guard let self else { return false }
            return self.geometry.collapsedLocalHitRect.contains(topLeft)
        }
        tracking.isPointInInteractiveCard = { [weak self] topLeft in
            guard let self else { return false }
            return self.ringFrameInPanel.insetBy(dx: -12, dy: -12).contains(topLeft)
        }
        tracking.onMouseEntered = { [weak self] in
            MainActor.assumeIsolated {
                self?.evaluatePointerLocation(NSEvent.mouseLocation)
            }
        }
        tracking.onMouseExited = { [weak self] in
            MainActor.assumeIsolated {
                self?.evaluatePointerLocation(NSEvent.mouseLocation)
            }
        }
        tracking.shouldInterceptRingClick = { [weak self] point in
            guard let self else { return false }
            return self.isPointOnPerimeterRing(point)
        }
        tracking.onRingClicked = { [weak self] in
            MainActor.assumeIsolated {
                self?.handleRingClicked()
            }
        }

        let cardView = DynamicIslandCardView(
            store: store,
            bridge: bridge,
            onToggleExpand: { [weak self] in
                self?.toggleExpanded()
            },
            onOpenMainWindow: { [weak self] in
                guard let self else { return }
                self.collapse()
                self.onOpenMainWindow()
            },
            onSetQuickAddVisible: { [weak self] visible in
                self?.setQuickAddVisible(visible)
            },
            onSubmitQuickAdd: { [weak self] text in
                self?.submitQuickAdd(text)
            },
            onTaskInteraction: { [weak self] in
                self?.cancelPeekDismissTimer()
                self?.cancelCollapseTimer()
            },
            onMeasuredHeightChange: { [weak self] measured in
                self?.handleMeasuredCardHeight(measured)
            },
            onRingFrameChange: { [weak self] frame in
                self?.ringFrameInPanel = frame
            },
            onSetTimerLensVisible: { [weak self] open in
                self?.setTimerLensVisible(open)
            }
        )

        let hosting = NSHostingView(rootView: cardView)
        hosting.frame = tracking.bounds
        hosting.autoresizingMask = [.width, .height]
        hosting.wantsLayer = true
        hosting.layer?.backgroundColor = NSColor.clear.cgColor

        tracking.addSubview(hosting)
        panel.contentView = tracking

        self.panel = panel
        self.trackingView = tracking
        self.hostingView = hosting
    }

    // MARK: - Ground-Truth Screen-Coordinate Hover Engine (Zero Task Hop Per Pixel)

    private func installMouseMoveMonitors() {
        if globalMouseMoveMonitor == nil {
            globalMouseMoveMonitor = NSEvent.addGlobalMonitorForEvents(
                matching: [.mouseMoved]
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.evaluatePointerLocation(NSEvent.mouseLocation)
                }
            }
        }

        if localMouseMoveMonitor == nil {
            localMouseMoveMonitor = NSEvent.addLocalMonitorForEvents(
                matching: [.mouseMoved]
            ) { [weak self] event in
                MainActor.assumeIsolated {
                    self?.evaluatePointerLocation(NSEvent.mouseLocation)
                }
                return event
            }
        }
    }

    private func evaluatePointerLocation(_ mouseLoc: NSPoint) {
        guard !isShuttingDown, !isDisplaySleepingOrLocked, let panel else { return }

        if !bridge.isExpanded {
            // Non-notch displays dynamically follow the active screen under the pointer.
            if !geometry.hasHardwareCutout, let currentGeo = NotchGeometry.currentOrNil(), currentGeo.screenFrame != geometry.screenFrame {
                geometry = currentGeo
                bridge.geometry = currentGeo
                applyPanelFrame(forExpanded: false)
            }

            if store.settings.islandHoverEnabled && geometry.hoverTriggerRect.contains(mouseLoc) {
                bridge.isHoveringCollapsed = true
                scheduleHoverDwellExpand()
            } else {
                cancelHoverDwellTimer()
                bridge.isHoveringCollapsed = false
            }
            return
        }

        // Expanded state: evaluate continuous safe zone.
        cancelHoverDwellTimer()
        if geometry.isPointInExpandedSafeZone(mouseLoc, expandedPanelFrame: panel.frame) {
            isPointerInside = true
            hasPointerEnteredSinceExpand = true
            cancelCollapseTimer()
            cancelPeekDismissTimer()

            let topLeftInPanel = CGPoint(
                x: mouseLoc.x - panel.frame.minX,
                y: panel.frame.maxY - mouseLoc.y
            )
            setRingHovered(isPointOnPerimeterRing(topLeftInPanel))
        } else {
            isPointerInside = false
            setRingHovered(false)
            guard !bridge.showsQuickAdd else { return }
            guard !bridge.showsTimerLens else { return }
            guard !(expandReason == .preMidnightPrompt && store.activePreMidnightPrompt != nil) else { return }
            // Only auto-collapse on mouse exit if expanded via hover OR the pointer actually entered the card.
            // Prevents Preview Now / ⇧⌘D / Menu Bar / Focus Start from vanishing after 0.42s on 1px stray moves!
            guard expandReason == .hover || hasPointerEnteredSinceExpand else { return }
            scheduleCollapseAfterGrace()
        }
    }

    private func isPointOnPerimeterRing(_ point: CGPoint) -> Bool {
        guard bridge.isExpanded, ringFrameInPanel.width > 20, ringFrameInPanel.height > 20 else {
            return false
        }
        return TopCenterRoundedRectPath.isPointOnPerimeterRing(
            point,
            in: ringFrameInPanel,
            cornerRadius: geometry.bottomCornerRadius,
            inset: 4.5 * 0.45,
            lineWidth: 2.75,
            bandHalfWidth: 11.0
        )
    }

    private func setRingHovered(_ hovering: Bool) {
        guard bridge.isRingHovered != hovering else { return }
        bridge.isRingHovered = hovering
        if hovering {
            NSCursor.pointingHand.set()
        } else if isPointerInside {
            NSCursor.arrow.set()
        }
    }

    private func handleRingClicked() {
        cancelPeekDismissTimer()
        cancelCollapseTimer()
        setTimerLensVisible(!bridge.showsTimerLens)
    }

    private func setTimerLensVisible(_ open: Bool) {
        guard bridge.showsTimerLens != open else { return }
        if open && bridge.showsQuickAdd {
            bridge.showsQuickAdd = false
            relinquishKeyboardFocus()
        }
        bridge.showsTimerLens = open
        if open {
            cancelCollapseTimer()
            cancelPeekDismissTimer()
            installClickDismissMonitors()
        }
    }

    private func handleMeasuredCardHeight(_ height: CGFloat) {
        let rounded = ceil(height)
        guard abs(rounded - measuredCardHeight) >= 2 else { return }
        measuredCardHeight = rounded
        if bridge.isExpanded {
            applyPanelFrame(forExpanded: true)
        }
    }

    private func targetPanelFrame(forExpanded expanded: Bool) -> NSRect {
        if expanded {
            let fallbackCardHeight = DynamicIslandCardView.estimatedCardHeight(
                for: store,
                showsQuickAdd: bridge.showsQuickAdd
            )
            let effectiveCardHeight: CGFloat
            if measuredCardHeight > 0 {
                effectiveCardHeight = measuredCardHeight
            } else if let hostingView {
                hostingView.layoutSubtreeIfNeeded()
                let fittingTotal = hostingView.fittingSize.height
                let fittingCardHeight = max(0, fittingTotal - geometry.topBridgeHeight - geometry.bottomShadowGutter)
                effectiveCardHeight = max(fittingCardHeight, fallbackCardHeight)
            } else {
                effectiveCardHeight = fallbackCardHeight
            }
            return geometry.expandedFrame(cardHeight: effectiveCardHeight)
        }
        return geometry.collapsedFrame
    }

    private func applyPanelFrame(forExpanded expanded: Bool) {
        guard let panel else { return }
        let frame = targetPanelFrame(forExpanded: expanded)
        if panel.frame != frame {
            panel.setFrame(frame, display: true)
        }
    }

    // MARK: - Quick-Add Interaction (No Cross-Space Yank!)

    private func setQuickAddVisible(_ visible: Bool) {
        guard bridge.showsQuickAdd != visible else { return }
        bridge.showsQuickAdd = visible
        measuredCardHeight = 0
        cancelPeekDismissTimer()
        cancelCollapseTimer()

        if visible {
            bridge.showsTimerLens = false
            installClickDismissMonitors()
            if let frontmost = NSWorkspace.shared.frontmostApplication,
               frontmost.processIdentifier != ProcessInfo.processInfo.processIdentifier {
                previousFrontmostApp = frontmost
            }
            panel?.allowsKeyboardInput = true
            // Make key WITHOUT activateAllWindows so Main Window on Space 1 never yanks a Space 2 full-screen user.
            panel?.makeKeyAndOrderFront(nil)
            if !(panel?.isKeyWindow ?? false) {
                NSApp.activate(ignoringOtherApps: false)
                panel?.makeKeyAndOrderFront(nil)
            }
        } else {
            relinquishKeyboardFocus()
        }

        applyPanelFrame(forExpanded: bridge.isExpanded)
    }

    private func submitQuickAdd(_ rawText: String) {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            setQuickAddVisible(false)
            return
        }

        store.addTask(title: trimmed, period: .thisDay)
        bridge.showsQuickAdd = false
        measuredCardHeight = 0
        relinquishKeyboardFocus()
        applyPanelFrame(forExpanded: bridge.isExpanded)
    }

    private func relinquishKeyboardFocus() {
        panel?.makeFirstResponder(nil)
        panel?.allowsKeyboardInput = false

        if !isMainWindowVisible() {
            if let prev = previousFrontmostApp, !prev.isTerminated {
                prev.activate(options: [])
            } else {
                NSApp.deactivate()
            }
        }
        previousFrontmostApp = nil
    }

    // MARK: - Timers

    private func scheduleHoverDwellExpand() {
        guard hoverDwellTimer == nil else { return }
        let timer = Timer(timeInterval: hoverDwellDelay, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, !self.isShuttingDown, !self.isDisplaySleepingOrLocked else { return }
                self.hoverDwellTimer = nil
                if !self.bridge.isExpanded,
                   self.store.settings.islandHoverEnabled,
                   self.geometry.hoverTriggerRect.contains(NSEvent.mouseLocation) {
                    self.expand(reason: .hover)
                }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        hoverDwellTimer = timer
    }

    private func cancelHoverDwellTimer() {
        hoverDwellTimer?.invalidate()
        hoverDwellTimer = nil
    }

    private func scheduleCollapseAfterGrace() {
        guard collapseTimer == nil else { return }
        let timer = Timer(timeInterval: collapseGraceDelay, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, !self.isShuttingDown else { return }
                self.collapseTimer = nil
                guard self.bridge.isExpanded, !self.bridge.showsQuickAdd, !self.bridge.showsTimerLens else { return }
                guard let panel = self.panel else { return }
                if !self.geometry.isPointInExpandedSafeZone(NSEvent.mouseLocation, expandedPanelFrame: panel.frame) {
                    self.collapse()
                }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        collapseTimer = timer
    }

    private func cancelCollapseTimer() {
        collapseTimer?.invalidate()
        collapseTimer = nil
    }

    private func schedulePanelShrink() {
        cancelPanelShrinkTimer()
        let timer = Timer(timeInterval: panelShrinkDelay, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, !self.isShuttingDown, !self.bridge.isExpanded else { return }
                self.panelShrinkTimer = nil
                self.applyPanelFrame(forExpanded: false)
                self.panel?.ignoresMouseEvents = false
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        panelShrinkTimer = timer
    }

    private func cancelPanelShrinkTimer() {
        panelShrinkTimer?.invalidate()
        panelShrinkTimer = nil
    }

    private func schedulePeekDismiss() {
        cancelPeekDismissTimer()
        let timer = Timer(timeInterval: peekDuration, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, !self.isShuttingDown, !self.isPointerInside, !self.bridge.showsQuickAdd, !self.bridge.showsTimerLens else { return }
                self.collapse()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        peekDismissTimer = timer
    }

    private func cancelPeekDismissTimer() {
        peekDismissTimer?.invalidate()
        peekDismissTimer = nil
    }

    // MARK: - Outside Click Dismiss (Both Global & Same-Process Local Clicks!)

    private func installClickDismissMonitors() {
        if globalClickMonitor == nil {
            globalClickMonitor = NSEvent.addGlobalMonitorForEvents(
                matching: [.leftMouseDown, .rightMouseDown]
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.bridge.isExpanded, let panel = self.panel else { return }
                    if !self.geometry.isPointInExpandedSafeZone(NSEvent.mouseLocation, expandedPanelFrame: panel.frame) {
                        self.collapse()
                    }
                }
            }
        }

        if localClickMonitor == nil {
            localClickMonitor = NSEvent.addLocalMonitorForEvents(
                matching: [.leftMouseDown, .rightMouseDown]
            ) { [weak self] event in
                MainActor.assumeIsolated {
                    guard let self, self.bridge.isExpanded, let panel = self.panel else { return }
                    if event.window !== panel && !self.geometry.isPointInExpandedSafeZone(NSEvent.mouseLocation, expandedPanelFrame: panel.frame) {
                        self.collapse()
                    }
                }
                return event
            }
        }
    }

    private func removeClickDismissMonitors() {
        if let monitor = globalClickMonitor {
            NSEvent.removeMonitor(monitor)
            globalClickMonitor = nil
        }
        if let monitor = localClickMonitor {
            NSEvent.removeMonitor(monitor)
            localClickMonitor = nil
        }
    }

    // MARK: - Store Observation (Structural Changes ONLY — Zero 1s Focus-Tick Thrashing!)

    private func startStoreObservation() {
        guard !isObservingStore else { return }
        isObservingStore = true
        lastObservedPopupInterval = store.settings.islandPopupIntervalHours
        lastObservedTaskCount = store.tasks.count
        lastObservedHasPreMidnightPrompt = store.activePreMidnightPrompt != nil
        lastObservedFocusTaskId = store.activeFocusSession?.taskId
        lastObservedFocusPaused = store.activeFocusSession?.isPaused
        observeStoreChanges()
    }

    private func observeStoreChanges() {
        guard !isShuttingDown else { return }
        withObservationTracking { [weak self] in
            guard let self else { return }
            _ = self.store.settings.islandPopupIntervalHours
            _ = self.store.tasks.count
            _ = self.store.activePreMidnightPrompt?.taskId
            _ = self.store.activeFocusSession?.taskId
            _ = self.store.activeFocusSession?.isPaused
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, !self.isShuttingDown else { return }

                let interval = self.store.settings.islandPopupIntervalHours
                if interval != self.lastObservedPopupInterval {
                    self.reschedulePeriodicPopup()
                }

                let taskCount = self.store.tasks.count
                let hasPrompt = self.store.activePreMidnightPrompt != nil
                let focusTaskId = self.store.activeFocusSession?.taskId
                let focusPaused = self.store.activeFocusSession?.isPaused

                let focusJustStarted = focusTaskId != nil && focusTaskId != self.lastObservedFocusTaskId
                let structureChanged = taskCount != self.lastObservedTaskCount
                    || hasPrompt != self.lastObservedHasPreMidnightPrompt
                    || (focusTaskId != nil) != (self.lastObservedFocusTaskId != nil)

                self.lastObservedTaskCount = taskCount
                self.lastObservedHasPreMidnightPrompt = hasPrompt
                self.lastObservedFocusTaskId = focusTaskId
                self.lastObservedFocusPaused = focusPaused

                if structureChanged {
                    self.measuredCardHeight = 0
                    if self.bridge.isExpanded {
                        self.applyPanelFrame(forExpanded: true)
                    }
                }

                if focusJustStarted {
                    self.expand(reason: .manualPreview)
                    self.schedulePeekDismiss()
                }

                self.observeStoreChanges()
            }
        }
    }

    // MARK: - System Observers (Multi-Monitor, Clamshell, Display Sleep/Wake & Screen Lock)

    private func handleScreenChange() {
        guard !isShuttingDown else { return }
        ringFrameInPanel = .zero
        measuredCardHeight = 0

        guard let newGeo = NotchGeometry.currentOrNil() else {
            panel?.orderOut(nil)
            return
        }

        geometry = newGeo
        bridge.geometry = newGeo
        if !isDisplaySleepingOrLocked {
            applyPanelFrame(forExpanded: bridge.isExpanded)
            panel?.orderFrontRegardless()
        }
    }

    private func handleSleepOrLock() {
        isDisplaySleepingOrLocked = true
        periodicPopupTimer?.invalidate()
        periodicPopupTimer = nil
        collapse()
    }

    private func handleWakeOrUnlock() {
        isDisplaySleepingOrLocked = false
        handleScreenChange()
        reschedulePeriodicPopup()
    }

    private func installSystemObservers() {
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleScreenChange()
            }
        }

        let wsCenter = NSWorkspace.shared.notificationCenter
        workspaceObservers = [
            wsCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in self?.handleWakeOrUnlock() }
            },
            wsCenter.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in self?.handleWakeOrUnlock() }
            },
            wsCenter.addObserver(forName: NSWorkspace.sessionDidBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in self?.handleWakeOrUnlock() }
            },
            wsCenter.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in self?.handleSleepOrLock() }
            },
            wsCenter.addObserver(forName: NSWorkspace.sessionDidResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in self?.handleSleepOrLock() }
            }
        ]
    }
}
