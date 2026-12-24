import AppKit
import Observation
import SwiftUI
import TaskatyCore

/// Manages the single desktop `NSWindow` hosting `MainWindowView`.
///
/// Closing the window (`×` button or `⌘W`) ONLY hides it to the background so the Dynamic Island,
/// midnight timers, and top menu bar item continue running uninterrupted.
@MainActor
public final class MainWindowController: NSObject, NSWindowDelegate {
    private let store: TaskStore
    private let onPreviewDynamicIsland: () -> Void

    private var window: NSWindow?
    private var hostingView: NSHostingView<MainWindowView>?
    private var newTaskTrigger: Int = 0
    private var isObservingTheme = false
    private var lastObservedTheme: ThemeMode?

    public init(store: TaskStore, onPreviewDynamicIsland: @escaping () -> Void) {
        self.store = store
        self.onPreviewDynamicIsland = onPreviewDynamicIsland
        super.init()
    }

    public var isVisible: Bool {
        window?.isVisible ?? false
    }

    public func showWindow(activating: Bool = true) {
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
        window?.orderOut(nil)
    }

    public func triggerNewTask() {
        showWindow(activating: true)
        newTaskTrigger &+= 1
        hostingView?.rootView = makeRootView()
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
            newTaskTrigger: newTaskTrigger,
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
        guard !isObservingTheme else { return }
        isObservingTheme = true
        observeTheme()
    }

    private func observeTheme() {
        withObservationTracking { [weak self] in
            guard let self else { return }
            _ = self.store.settings.themeMode
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if self.store.settings.themeMode != self.lastObservedTheme {
                    self.applyWindowAppearance()
                }
                self.observeTheme()
            }
        }
    }

    // MARK: - NSWindowDelegate (Keep Running in Background on Close)

    public func windowShouldClose(_ sender: NSWindow) -> Bool {
        // Hide window instead of destroying it or quitting the app.
        sender.orderOut(nil)
        return false
    }
}
