import AppKit
import Observation
import SwiftUI
import TaskatyCore

/// Manages the single desktop `NSWindow` hosting `MainWindowView`.
///
/// Closing the window (`×` button or `⌘W`) safely hides it to the background so the Dynamic Island,
/// midnight timers, and top menu bar item continue running uninterrupted — cleanly cancelling
/// sheets/open panels/popovers, exiting macOS native full-screen first, and guarding deferred
/// `orderOut` calls with a monotonic generation counter so reopening never races with a stale hide.
@MainActor
public final class MainWindowController: NSObject, NSWindowDelegate {
    private let store: TaskStore
    private let onPreviewDynamicIsland: () -> Void
    private let bridge = MainWindowBridge()

    private var window: NSWindow?
    private var hostingView: NSHostingView<MainWindowView>?
    private var isObservingTheme = false
    private var lastObservedTheme: ThemeMode?
    private var pendingHideAfterExitFullScreen = false
    private var isTransitioningFullScreen = false
    private var pendingHideAfterEnterFullScreen = false
    private var hideGeneration: UInt64 = 0
    nonisolated(unsafe) private var isShuttingDown = false

    public init(store: TaskStore, onPreviewDynamicIsland: @escaping () -> Void) {
        self.store = store
        self.onPreviewDynamicIsland = onPreviewDynamicIsland
        super.init()
    }

    deinit {
        isShuttingDown = true
    }

    public var rawWindow: NSWindow? {
        window
    }

    public var isVisible: Bool {
        window?.isVisible ?? false
    }

    /// `true` only when the main window is genuinely visible on the user's current Space.
    public var isVisibleOnActiveSpace: Bool {
        guard let window else { return false }
        return window.isVisible && !window.isMiniaturized && window.isOnActiveSpace
    }

    public func showWindow(activating: Bool = true) {
        // Bump generation immediately so any queued async hide/exit-fullscreen orderOut aborts cleanly.
        hideGeneration &+= 1
        pendingHideAfterExitFullScreen = false
        pendingHideAfterEnterFullScreen = false

        ensureWindow()
        applyWindowAppearance()
        guard let window else { return }

        if window.isMiniaturized {
            window.deminiaturize(nil)
        }
        window.makeKeyAndOrderFront(nil)
        if activating {
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    public func hideWindow() {
        guard let window else { return }
        safelyHide(window)
    }

    public func triggerNewTask() {
        showWindow(activating: true)
        bridge.newTaskTrigger &+= 1
    }

    // MARK: - Safe Background Hide (Zero Black Screen, Zero Close Freeze, Zero Races)

    private func safelyHide(_ targetWindow: NSWindow) {
        guard !isShuttingDown else { return }

        // 1. Cancel any orphaned standalone NSOpenPanel / NSSavePanel belonging to the app.
        for candidate in NSApp.windows {
            if let openPanel = candidate as? NSOpenPanel, openPanel.isVisible {
                openPanel.cancel(nil)
            } else if let savePanel = candidate as? NSSavePanel, savePanel.isVisible {
                savePanel.cancel(nil)
            }
        }

        // 2. Dismiss child popover windows cleanly so they never float over an empty desktop.
        if let children = targetWindow.childWindows {
            for child in children where child !== targetWindow {
                child.orderOut(nil)
            }
        }

        // 3. Cancel attached sheets and clear first responder.
        let hadAttachedSheet = !targetWindow.sheets.isEmpty
        for sheet in targetWindow.sheets {
            targetWindow.endSheet(sheet, returnCode: .cancel)
        }
        targetWindow.makeFirstResponder(nil)

        // 4. Handle mid-enter full-screen transition safely so user is never trapped on a black Space.
        if isTransitioningFullScreen && !targetWindow.styleMask.contains(.fullScreen) {
            pendingHideAfterEnterFullScreen = true
            return
        }

        // 5. If in native macOS Full-Screen, exit full-screen FIRST before calling orderOut.
        if targetWindow.styleMask.contains(.fullScreen) {
            pendingHideAfterExitFullScreen = true
            if !isTransitioningFullScreen {
                targetWindow.toggleFullScreen(nil)
            }
            return
        }

        // 6. Defer orderOut off the synchronous windowShouldClose transaction, waiting for any sheet to close.
        hideGeneration &+= 1
        let gen = hideGeneration
        let delay: TimeInterval = hadAttachedSheet ? 0.28 : 0.0
        scheduleDeferredOrderOut(targetWindow, generation: gen, delay: delay)
    }

    private func scheduleDeferredOrderOut(_ targetWindow: NSWindow, generation: UInt64, delay: TimeInterval, attemptsRemaining: Int = 6) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self, weak targetWindow] in
            guard let self,
                  !self.isShuttingDown,
                  self.hideGeneration == generation,
                  !self.pendingHideAfterExitFullScreen,
                  !self.pendingHideAfterEnterFullScreen,
                  let w = targetWindow,
                  !w.styleMask.contains(.fullScreen) else {
                return
            }

            if w.attachedSheet != nil && attemptsRemaining > 0 {
                self.scheduleDeferredOrderOut(w, generation: generation, delay: 0.08, attemptsRemaining: attemptsRemaining - 1)
                return
            }

            w.orderOut(nil)
        }
    }

    // MARK: - Window Creation & Appearance

    private func ensureWindow() {
        guard window == nil else { return }

        let initialRect = NSRect(x: 0, y: 0, width: 960, height: 660)
        let window = NSWindow(
            contentRect: initialRect,
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "Taskaty"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 780, height: 540)
        window.collectionBehavior = [.fullScreenPrimary]
        window.delegate = self

        let hosting = NSHostingView(rootView: makeRootView())
        hosting.autoresizingMask = [.width, .height]
        window.contentView = hosting
        window.center()

        self.window = window
        self.hostingView = hosting

        applyWindowAppearance()
        startThemeObservation()
    }

    private func makeRootView() -> MainWindowView {
        MainWindowView(
            store: store,
            bridge: bridge,
            onPreviewDynamicIsland: onPreviewDynamicIsland
        )
    }

    private func applyWindowAppearance() {
        guard let window else { return }
        let theme = store.settings.themeMode
        lastObservedTheme = theme
        window.appearance = NSAppearance(named: theme == .dark ? .darkAqua : .aqua)
        window.backgroundColor = theme == .dark
            ? NSColor(srgbRed: 0.055, green: 0.055, blue: 0.063, alpha: 1.0)
            : NSColor(srgbRed: 0.969, green: 0.961, blue: 0.941, alpha: 1.0)
    }

    private func startThemeObservation() {
        guard !isObservingTheme, !isShuttingDown else { return }
        isObservingTheme = true
        observeTheme()
    }

    private func observeTheme() {
        guard !isShuttingDown else { return }
        withObservationTracking { [weak self] in
            guard let self, !self.isShuttingDown else { return }
            _ = self.store.settings.themeMode
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, !self.isShuttingDown else { return }
                if self.store.settings.themeMode != self.lastObservedTheme {
                    self.applyWindowAppearance()
                }
                self.observeTheme()
            }
        }
    }

    // MARK: - NSWindowDelegate (Keep Running in Background on Close)

    public func windowShouldClose(_ sender: NSWindow) -> Bool {
        safelyHide(sender)
        return false
    }

    public func windowWillEnterFullScreen(_ notification: Notification) {
        isTransitioningFullScreen = true
    }

    public func windowDidEnterFullScreen(_ notification: Notification) {
        isTransitioningFullScreen = false
        if pendingHideAfterEnterFullScreen, let window {
            pendingHideAfterEnterFullScreen = false
            pendingHideAfterExitFullScreen = true
            window.toggleFullScreen(nil)
        }
    }

    public func windowDidFailToEnterFullScreen(_ window: NSWindow) {
        isTransitioningFullScreen = false
        if pendingHideAfterEnterFullScreen {
            pendingHideAfterEnterFullScreen = false
            hideGeneration &+= 1
            scheduleDeferredOrderOut(window, generation: hideGeneration, delay: 0.0)
        }
    }

    public func windowWillExitFullScreen(_ notification: Notification) {
        isTransitioningFullScreen = true
    }

    public func windowDidExitFullScreen(_ notification: Notification) {
        isTransitioningFullScreen = false
        guard pendingHideAfterExitFullScreen, let window else { return }
        pendingHideAfterExitFullScreen = false
        hideGeneration &+= 1
        scheduleDeferredOrderOut(window, generation: hideGeneration, delay: 0.0)
    }

    public func windowDidFailToExitFullScreen(_ window: NSWindow) {
        isTransitioningFullScreen = false
        pendingHideAfterExitFullScreen = false
    }
}
