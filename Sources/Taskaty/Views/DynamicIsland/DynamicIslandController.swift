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

/// Manages the floating `DynamicIslandPanel`, native hover detection (zero Accessibility
/// permissions required), touchscreen tap toggle, periodic auto-popup timer, and screen changes.
@MainActor
public final class DynamicIslandController {
    private let store: TaskStore
    private let onOpenMainWindow: () -> Void

    private var geometry: NotchGeometry
    private var panel: DynamicIslandPanel?
    private var trackingView: DynamicIslandTrackingContainerView?
    private var hostingView: NSHostingView<DynamicIslandCardView>?

    public private(set) var isExpanded: Bool = false
    private var isPointerInside: Bool = false
    private var showsQuickAdd: Bool = false
    private var isRingHovered: Bool = false
    private var isTimerLensOpen: Bool = false
    private var ringFrameInPanel: CGRect = .zero
    private var isShuttingDown: Bool = false
    private var expandReason: DynamicIslandExpandReason = .hover
    private var measuredCardHeight: CGFloat = 0
    private weak var previousFrontmostApp: NSRunningApplication?

    nonisolated(unsafe) private var collapseTimer: Timer?
    nonisolated(unsafe) private var peekDismissTimer: Timer?
    nonisolated(unsafe) private var periodicPopupTimer: Timer?
    nonisolated(unsafe) private var globalClickMonitor: Any?
    nonisolated(unsafe) private var screenObserver: NSObjectProtocol?
    nonisolated(unsafe) private var wakeObserver: NSObjectProtocol?

    private var lastObservedPopupInterval: Double = -1
    private var isObservingStore = false

    private let collapseGraceDelay: TimeInterval = 0.38
    private let peekDuration: TimeInterval = 8.5

    public init(store: TaskStore, onOpenMainWindow: @escaping () -> Void) {
        self.store = store
        self.onOpenMainWindow = onOpenMainWindow
        self.geometry = NotchGeometry.current()
    }

    deinit {
        isShuttingDown = true
        collapseTimer?.invalidate()
        peekDismissTimer?.invalidate()
        periodicPopupTimer?.invalidate()
        if let monitor = globalClickMonitor {
            NSEvent.removeMonitor(monitor)
        }
        if let token = screenObserver {
            NotificationCenter.default.removeObserver(token)
        }
        if let token = wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(token)
        }
    }

    // MARK: - Lifecycle

    /// Creates, positions, and displays the collapsed Dynamic Island panel and starts timers/observers.
    public func show() {
        geometry = NotchGeometry.current()

        if panel == nil {
            buildPanel()
            installSystemObservers()
            startStoreObservation()
        }

        applyFrame(animated: false)
        panel?.orderFrontRegardless()
        reschedulePeriodicPopup()
    }

    /// Expands the Dynamic Island card smoothly for the given trigger reason.
    public func expand(reason: DynamicIslandExpandReason) {
        if panel == nil {
            show()
        }

        cancelCollapseTimer()
        cancelPeekDismissTimer()

        expandReason = reason
        isExpanded = true
        refreshHostedView()
        applyFrame(animated: true)
        panel?.orderFrontRegardless()

        if reason == .periodicPeek {
            schedulePeekDismiss()
        }

        if reason == .tap || reason == .periodicPeek || reason == .manualPreview || reason == .preMidnightPrompt {
            installGlobalClickMonitor()
        }
    }

    /// Collapses the Dynamic Island back into its minimal pill above/around the hardware cutout.
    public func collapse() {
        cancelCollapseTimer()
        cancelPeekDismissTimer()
        removeGlobalClickMonitor()

        if showsQuickAdd {
            showsQuickAdd = false
            relinquishKeyboardFocus()
        }

        measuredCardHeight = 0
        isTimerLensOpen = false
        setRingHovered(false)
        ringFrameInPanel = .zero
        guard isExpanded else { return }
        isExpanded = false
        refreshHostedView()
        applyFrame(animated: true)
    }

    /// Toggles between collapsed and expanded states (used by M5 Pro touch tap & menu bar).
    public func toggleExpanded() {
        if isExpanded {
            collapse()
        } else {
            expand(reason: .tap)
        }
    }

    /// Triggers an immediate manual peek preview (e.g. from Settings or Menu Bar).
    public func previewPeek() {
        expand(reason: .manualPreview)
        schedulePeekDismiss()
    }

    /// Reschedules the periodic check-in popup timer according to `store.settings.islandPopupIntervalHours`.
    public func reschedulePeriodicPopup() {
        periodicPopupTimer?.invalidate()
        periodicPopupTimer = nil

        let hours = store.settings.islandPopupIntervalHours
        lastObservedPopupInterval = hours
        guard hours > 0 else { return }

        let intervalSeconds = max(60.0, hours * 3600.0)
        let timer = Timer(timeInterval: intervalSeconds, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                // Only peek if not already expanded and user isn't interacting.
                if !self.isExpanded && !self.showsQuickAdd {
                    self.expand(reason: .periodicPeek)
                }
            }
        }
        timer.tolerance = min(30.0, intervalSeconds * 0.05)
        RunLoop.main.add(timer, forMode: .common)
        periodicPopupTimer = timer
    }

    // MARK: - Panel Setup

    private func buildPanel() {
        let initialFrame = geometry.collapsedFrame
        let panel = DynamicIslandPanel(contentRect: initialFrame)

        let tracking = DynamicIslandTrackingContainerView(
            frame: NSRect(origin: .zero, size: initialFrame.size)
        )
        tracking.autoresizingMask = [.width, .height]
        tracking.onMouseEntered = { [weak self] in
            Task { @MainActor [weak self] in
                self?.handleMouseEntered()
            }
        }
        tracking.onMouseExited = { [weak self] in
            Task { @MainActor [weak self] in
                self?.handleMouseExited()
            }
        }
        tracking.onMouseMoved = { [weak self] point in
            Task { @MainActor [weak self] in
                self?.handleMouseMoved(at: point)
            }
        }
        tracking.shouldInterceptRingClick = { [weak self] point in
            guard let self else { return false }
            return self.isPointOnPerimeterRing(point)
        }
        tracking.onRingClicked = { [weak self] in
            Task { @MainActor [weak self] in
                self?.handleRingClicked()
            }
        }

        let hosting = NSHostingView(rootView: makeCardView())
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

    private func makeCardView() -> DynamicIslandCardView {
        DynamicIslandCardView(
            store: store,
            geometry: geometry,
            isExpanded: isExpanded,
            isHoveringCollapsed: isPointerInside && !isExpanded,
            showsQuickAdd: showsQuickAdd,
            isRingHovered: isRingHovered,
            showsTimerLens: isTimerLensOpen,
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
    }

    private func isPointOnPerimeterRing(_ point: CGPoint) -> Bool {
        guard isExpanded, ringFrameInPanel.width > 20, ringFrameInPanel.height > 20 else {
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

    private func handleMouseMoved(at point: CGPoint) {
        guard isExpanded else {
            setRingHovered(false)
            return
        }
        setRingHovered(isPointOnPerimeterRing(point))
    }

    private func setRingHovered(_ hovering: Bool) {
        guard isRingHovered != hovering else { return }
        isRingHovered = hovering
        if hovering {
            NSCursor.pointingHand.set()
        } else {
            NSCursor.arrow.set()
        }
        refreshHostedView()
    }

    private func handleRingClicked() {
        cancelPeekDismissTimer()
        cancelCollapseTimer()
        setTimerLensVisible(!isTimerLensOpen)
    }

    private func setTimerLensVisible(_ open: Bool) {
        guard isTimerLensOpen != open else { return }
        if open && showsQuickAdd {
            showsQuickAdd = false
            relinquishKeyboardFocus()
        }
        isTimerLensOpen = open
        if open {
            cancelCollapseTimer()
            cancelPeekDismissTimer()
            installGlobalClickMonitor()
        }
        refreshHostedView()
    }

    private func handleMeasuredCardHeight(_ height: CGFloat) {
        let rounded = ceil(height)
        guard abs(rounded - measuredCardHeight) >= 1 else { return }
        measuredCardHeight = rounded
        if isExpanded {
            // Smoothly retarget via NSAnimationContext so AppKit cleanly supersedes
            // any in-flight expand/resize animation instead of fighting a synchronous setFrame.
            applyFrame(animated: true, duration: 0.14)
        }
    }

    private func refreshHostedView() {
        hostingView?.rootView = makeCardView()
    }

    private func targetPanelFrame() -> NSRect {
        if isExpanded {
            let fallbackCardHeight = DynamicIslandCardView.estimatedCardHeight(
                for: store,
                showsQuickAdd: showsQuickAdd
            )
            let fittingCardHeight: CGFloat
            if let hostingView {
                hostingView.layoutSubtreeIfNeeded()
                let fittingTotal = hostingView.fittingSize.height
                fittingCardHeight = max(0, fittingTotal - geometry.topBridgeHeight - geometry.bottomShadowGutter)
            } else {
                fittingCardHeight = 0
            }
            let effectiveCardHeight = measuredCardHeight > 0
                ? measuredCardHeight
                : max(fittingCardHeight, fallbackCardHeight)
            return geometry.expandedFrame(cardHeight: effectiveCardHeight)
        }
        return geometry.collapsedFrame
    }

    private func applyFrame(animated: Bool, duration: TimeInterval = 0.25) {
        guard let panel else { return }
        let frame = targetPanelFrame()

        if animated {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = duration
                context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                panel.animator().setFrame(frame, display: true)
            }
        } else {
            panel.setFrame(frame, display: true)
        }
    }

    // MARK: - Quick-Add Interaction

    private func setQuickAddVisible(_ visible: Bool) {
        guard showsQuickAdd != visible else { return }
        showsQuickAdd = visible
        measuredCardHeight = 0
        cancelPeekDismissTimer()
        cancelCollapseTimer()

        if visible {
            isTimerLensOpen = false
            installGlobalClickMonitor()
            if let frontmost = NSWorkspace.shared.frontmostApplication,
               frontmost.processIdentifier != ProcessInfo.processInfo.processIdentifier {
                previousFrontmostApp = frontmost
            }
            panel?.allowsKeyboardInput = true
            NSApp.activate(ignoringOtherApps: true)
            panel?.makeKeyAndOrderFront(nil)
        } else {
            relinquishKeyboardFocus()
        }

        refreshHostedView()
        applyFrame(animated: true)
    }

    private func submitQuickAdd(_ rawText: String) {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            setQuickAddVisible(false)
            return
        }

        store.addTask(title: trimmed, period: .thisDay)
        showsQuickAdd = false
        measuredCardHeight = 0
        relinquishKeyboardFocus()
        refreshHostedView()
        applyFrame(animated: true)
    }

    /// Safely hands back keyboard focus without calling AppKit's forbidden `resignKey()`.
    private func relinquishKeyboardFocus() {
        panel?.makeFirstResponder(nil)
        panel?.allowsKeyboardInput = false

        let hasVisibleMainWindow = NSApp.windows.contains { window in
            window !== panel && window.isVisible && !window.isMiniaturized
        }
        if !hasVisibleMainWindow {
            if let prev = previousFrontmostApp, !prev.isTerminated {
                prev.activate(options: [])
            } else {
                NSApp.deactivate()
            }
        }
        previousFrontmostApp = nil
    }

    // MARK: - Hover, Tap & Auto-Dismiss

    private func handleMouseEntered() {
        isPointerInside = true
        cancelCollapseTimer()
        cancelPeekDismissTimer()

        if !isExpanded {
            if store.settings.islandHoverEnabled {
                expand(reason: .hover)
            } else {
                refreshHostedView()
            }
        }
    }

    private func handleMouseExited() {
        isPointerInside = false
        setRingHovered(false)
        if !isExpanded {
            refreshHostedView()
            return
        }

        // Keep open while typing a new task, inspecting timers, or showing an unanswered pre-midnight prompt.
        guard !showsQuickAdd else { return }
        guard !isTimerLensOpen else { return }
        guard !(expandReason == .preMidnightPrompt && store.activePreMidnightPrompt != nil) else { return }

        scheduleCollapseAfterGrace()
    }

    private func scheduleCollapseAfterGrace() {
        cancelCollapseTimer()
        let timer = Timer(timeInterval: collapseGraceDelay, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, !self.isPointerInside, !self.showsQuickAdd else { return }
                self.collapse()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        collapseTimer = timer
    }

    private func cancelCollapseTimer() {
        collapseTimer?.invalidate()
        collapseTimer = nil
    }

    private func schedulePeekDismiss() {
        cancelPeekDismissTimer()
        let timer = Timer(timeInterval: peekDuration, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, !self.isPointerInside, !self.showsQuickAdd else { return }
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

    private func installGlobalClickMonitor() {
        guard globalClickMonitor == nil else { return }
        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown]
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isExpanded, let panel = self.panel else { return }
                let mouseLoc = NSEvent.mouseLocation
                if !panel.frame.contains(mouseLoc) {
                    self.collapse()
                }
            }
        }
    }

    private func removeGlobalClickMonitor() {
        if let monitor = globalClickMonitor {
            NSEvent.removeMonitor(monitor)
            globalClickMonitor = nil
        }
    }

    // MARK: - Store Observation (Dynamic Resizing + Popup Interval Rescheduling)

    private func startStoreObservation() {
        guard !isObservingStore else { return }
        isObservingStore = true
        observeStoreChanges()
    }

    private func observeStoreChanges() {
        guard !isShuttingDown else { return }
        withObservationTracking { [weak self] in
            guard let self else { return }
            _ = self.store.tasks
            _ = self.store.settings
            _ = self.store.activePreMidnightPrompt
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, !self.isShuttingDown else { return }
                if self.store.settings.islandPopupIntervalHours != self.lastObservedPopupInterval {
                    self.reschedulePeriodicPopup()
                }
                self.measuredCardHeight = 0
                self.refreshHostedView()
                if self.isExpanded {
                    self.applyFrame(animated: true)
                }
                self.observeStoreChanges()
            }
        }
    }

    // MARK: - System Observers

    private func installSystemObservers() {
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.geometry = NotchGeometry.current()
                self.refreshHostedView()
                self.applyFrame(animated: false)
            }
        }

        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.geometry = NotchGeometry.current()
                self.refreshHostedView()
                self.applyFrame(animated: false)
                self.reschedulePeriodicPopup()
            }
        }
    }
}
