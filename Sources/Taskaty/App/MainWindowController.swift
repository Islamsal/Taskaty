import AppKit
import Observation
import SwiftUI
import TaskatyCore

/// Manages the single desktop `NSWindow` hosting `MainWindowView`.
///
/// Closing the window (`×` button or `⌘W`) safely hides it to the background so the Dynamic Island,
/// midnight timers, and top menu bar item continue running uninterrupted — cleanly exiting macOS
/// native full-screen first and deferring `orderOut` out of AppKit's synchronous close transaction.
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
    private var isHidingScheduled = false
    nonisolated(unsafe) private var isShuttingDown = false

    public init(store: TaskStore, onPreviewDynamicIsland: @escaping () -> Void) {
        self.store = store
        self.onPreviewDynamicIsland = onPreviewDynamicIsland
        super.init()
    }

    deinit {
        isShuttingDown = true
    }

    public var isVisible: Bool {
        window?.isVisible ?? false
    }

    public func showWindow(activating: Bool = true) {
        pendingHideAfterExitFullScreen = false
        isHidingScheduled = false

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
        // Drive focus via observable bridge — never replace hostingView.rootView!
        bridge.newTaskTrigger &+= 1
    }

    // MARK: - Safe Background Hide (Zero Black Screen, Zero Close Freeze)

    private func safelyHide(_ targetWindow: NSWindow) {
        guard !isShuttingDown else { return }

        // 1. Cleanly cancel any attached sheets and relinquish first responder before hiding.
        for sheet in targetWindow.sheets {
            targetWindow.endSheet(sheet, returnCode: .cancel)
        }
        targetWindow.makeFirstResponder(nil)

        // 2. If in native macOS Full-Screen, exit full-screen FIRST before calling orderOut;
        //    hiding a full-screen window directly leaves the user trapped on an empty black Space!
        if targetWindow.styleMask.contains(.fullScreen) {
            pendingHideAfterExitFullScreen = true
            targetWindow.toggleFullScreen(nil)
            return
        }

        // 3. Defer orderOut off the synchronous windowShouldClose / AppKit close transaction.
        guard !isHidingScheduled else { return }
        isHidingScheduled = true
        DispatchQueue.main.async { [weak self, weak targetWindow] in
            guard let self else { return }
            defer { self.isHidingScheduled = false }
            guard !self.isShuttingDown,
                  !self.pendingHideAfterExitFullScreen,
                  let w = targetWindow,
                  !w.styleMask.contains(.fullScreen) else {
                return
            }
            if w.isMiniaturized {
                w.deminiaturize(nil)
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

    public func windowDidExitFullScreen(_ notification: Notification) {
        guard pendingHideAfterExitFullScreen else { return }
        pendingHideAfterExitFullScreen = false
        DispatchQueue.main.async { [weak self] in
            guard let self,
                  !self.isShuttingDown,
                  let w = self.window,
                  !w.styleMask.contains(.fullScreen) else {
                return
            }
            if w.isMiniaturized {
                w.deminiaturize(nil)
            }
            w.orderOut(nil)
        }
    }

    public func windowDidFailToExitFullScreen(_ window: NSWindow) {
        pendingHideAfterExitFullScreen = false
    }
}
