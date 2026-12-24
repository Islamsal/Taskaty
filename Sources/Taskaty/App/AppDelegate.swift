import AppKit
import Foundation
import TaskatyCore

/// Parsed launch flags supporting deterministic automated verification without altering normal UX.
public struct LaunchConfiguration: Equatable, Sendable {
    public var isDemoMode: Bool = false
    public var demoPreMidnight: Bool = false
    public var showIslandOnLaunch: Bool = false
    public var themeOverride: ThemeMode?
    public var accentOverride: AccentLight?
    public var snapshotOutputDirectory: String?

    public static func parse(arguments: [String] = CommandLine.arguments) -> LaunchConfiguration {
        var config = LaunchConfiguration()
        var index = 1
        while index < arguments.count {
            let arg = arguments[index]
            switch arg {
            case "--demo":
                config.isDemoMode = true
            case "--demo-premidnight":
                config.demoPreMidnight = true
            case "--show-island":
                config.showIslandOnLaunch = true
            case "--theme=light":
                config.themeOverride = .light
            case "--theme=dark":
                config.themeOverride = .dark
            case "--accent=blue", "--accent=iceblue":
                config.accentOverride = .iceBlue
            case "--accent=white":
                config.accentOverride = .white
            case "--render-snapshots":
                if index + 1 < arguments.count {
                    config.snapshotOutputDirectory = arguments[index + 1]
                    index += 1
                }
            default:
                if arg.hasPrefix("--render-snapshots=") {
                    config.snapshotOutputDirectory = String(arg.dropFirst("--render-snapshots=".count))
                }
            }
            index += 1
        }
        return config
    }
}

/// Application lifecycle delegate wiring together `TaskStore`, `MainWindowController`,
/// `DynamicIslandController`, `MenuBarController`, and the native macOS menu bar.
@MainActor
public final class AppDelegate: NSObject, NSApplicationDelegate {
    private var launchConfig = LaunchConfiguration.parse()
    private var store: TaskStore!
    private var islandController: DynamicIslandController!
    private var mainWindowController: MainWindowController!
    private var menuBarController: MenuBarController!
    private var allowTermination = false

    public func applicationDidFinishLaunching(_ notification: Notification) {
        launchConfig = LaunchConfiguration.parse()

        // Fast deterministic snapshot export mode for visual verification.
        if let outputDir = launchConfig.snapshotOutputDirectory {
            do {
                try SnapshotRenderer.renderAll(to: outputDir)
                fputs("Taskaty snapshots written to \(outputDir)\n", stdout)
                exit(0)
            } catch {
                fputs("Snapshot rendering failed: \(error.localizedDescription)\n", stderr)
                exit(1)
            }
        }

        // Single-instance safety (skipped in isolated --demo mode so automated checks can run cleanly).
        if !launchConfig.isDemoMode, let bundleId = Bundle.main.bundleIdentifier {
            let currentPID = ProcessInfo.processInfo.processIdentifier
            let existing = NSRunningApplication.runningApplications(withBundleIdentifier: bundleId)
                .first { $0.processIdentifier != currentPID }
            if let existing {
                existing.activate(options: [.activateAllWindows])
                allowTermination = true
                NSApp.terminate(nil)
                return
            }
        }

        setupStore()
        AppIconManager.shared.apply(config: store.settings.appIcon, persistToBundle: false)
        setupControllers()
        installApplicationMenu()

        menuBarController.install()
        islandController.show()

        if launchConfig.showIslandOnLaunch {
            islandController.expand(reason: .manualPreview)
        }

        mainWindowController.showWindow(activating: true)
    }

    public func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // Taskaty always stays running in the background (Dynamic Island + menu bar + timers).
        false
    }

    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        mainWindowController?.showWindow(activating: true)
        return true
    }

    public func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // Ensure no open sheet, file panel, or modal loop can ever block macOS quit/logout.
        prepareForTermination()
        if allowTermination {
            return .terminateNow
        }
        return .terminateNow
    }

    private func prepareForTermination() {
        for window in NSApp.windows {
            for sheet in window.sheets {
                window.endSheet(sheet, returnCode: .cancel)
            }
        }
        for window in NSApp.windows where window is NSPanel && window.isVisible {
            window.orderOut(nil)
        }
        if NSApp.modalWindow != nil {
            NSApp.abortModal()
        }
    }

    // MARK: - Setup

    private func setupStore() {
        let persistence: PersistenceManager
        if launchConfig.isDemoMode {
            let demoDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("taskaty-demo-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
            try? FileManager.default.removeItem(at: demoDir)
            persistence = PersistenceManager(baseDirectoryURL: demoDir)
        } else {
            persistence = PersistenceManager()
        }

        let taskStore = TaskStore(persistence: persistence, startTimers: true)

        if launchConfig.isDemoMode {
            taskStore.seedDemoTasks()
        }

        if launchConfig.themeOverride != nil || launchConfig.accentOverride != nil {
            taskStore.updateSettings { settings in
                if let theme = launchConfig.themeOverride {
                    settings.themeMode = theme
                }
                if let accent = launchConfig.accentOverride {
                    settings.accentLight = accent
                }
            }
        }

        if launchConfig.demoPreMidnight, let first = taskStore.activeTasks.first {
            taskStore.activePreMidnightPrompt = PreMidnightPrompt(
                taskId: first.id,
                taskTitle: first.title,
                timeUntilMidnight: 2 * 3600 + 18 * 60
            )
        }

        taskStore.onPreMidnightPrompt = { [weak self] _ in
            guard let self else { return }
            // If user added a task from the Dynamic Island while the main window is hidden,
            // keep the Dynamic Island open showing the "Switch to 24h?" banner.
            if !self.mainWindowController.isVisible {
                self.islandController.expand(reason: .preMidnightPrompt)
            }
        }

        self.store = taskStore
    }

    private func setupControllers() {
        islandController = DynamicIslandController(
            store: store,
            onOpenMainWindow: { [weak self] in
                self?.mainWindowController.showWindow(activating: true)
            }
        )

        mainWindowController = MainWindowController(
            store: store,
            onPreviewDynamicIsland: { [weak self] in
                self?.islandController.previewPeek()
            }
        )

        menuBarController = MenuBarController(
            store: store,
            onOpenMainWindow: { [weak self] in
                self?.mainWindowController.showWindow(activating: true)
            },
            onNewTask: { [weak self] in
                self?.mainWindowController.triggerNewTask()
            },
            onToggleDynamicIsland: { [weak self] in
                self?.islandController.toggleExpanded()
            },
            isIslandExpanded: { [weak self] in
                self?.islandController.isExpanded ?? false
            },
            onQuit: { [weak self] in
                self?.quitApp()
            }
        )
    }

    private func installApplicationMenu() {
        let mainMenu = NSMenu()

        // App menu
        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "About Taskaty", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())

        let toggleIsland = NSMenuItem(title: "Toggle Dynamic Island", action: #selector(handleToggleIslandMenu), keyEquivalent: "d")
        toggleIsland.keyEquivalentModifierMask = [.command, .shift]
        toggleIsland.target = self
        appMenu.addItem(toggleIsland)

        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide Taskaty", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let hideOthers = NSMenuItem(title: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(hideOthers)
        appMenu.addItem(.separator())

        let quitItem = NSMenuItem(title: "Quit Taskaty", action: #selector(handleQuitMenu), keyEquivalent: "q")
        quitItem.keyEquivalentModifierMask = [.command]
        quitItem.target = self
        appMenu.addItem(quitItem)

        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        // File menu
        let fileMenuItem = NSMenuItem()
        let fileMenu = NSMenu(title: "File")

        let newTaskItem = NSMenuItem(title: "New Task", action: #selector(handleNewTaskMenu), keyEquivalent: "n")
        newTaskItem.keyEquivalentModifierMask = [.command]
        newTaskItem.target = self
        fileMenu.addItem(newTaskItem)

        let openItem = NSMenuItem(title: "Open Taskaty", action: #selector(handleOpenWindowMenu), keyEquivalent: "o")
        openItem.keyEquivalentModifierMask = [.command]
        openItem.target = self
        fileMenu.addItem(openItem)

        fileMenu.addItem(.separator())

        let closeItem = NSMenuItem(title: "Hide Window", action: #selector(handleCloseWindowMenu), keyEquivalent: "w")
        closeItem.keyEquivalentModifierMask = [.command]
        closeItem.target = self
        fileMenu.addItem(closeItem)

        fileMenuItem.submenu = fileMenu
        mainMenu.addItem(fileMenuItem)

        // Edit menu (standard responder selectors for copy/paste/undo inside text fields)
        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = NSMenuItem(title: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(redo)
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        NSApp.mainMenu = mainMenu
    }

    // MARK: - Menu Actions

    @objc private func handleNewTaskMenu() {
        mainWindowController.triggerNewTask()
    }

    @objc private func handleOpenWindowMenu() {
        mainWindowController.showWindow(activating: true)
    }

    @objc private func handleCloseWindowMenu() {
        mainWindowController.hideWindow()
    }

    @objc private func handleToggleIslandMenu() {
        islandController.toggleExpanded()
    }

    @objc private func handleQuitMenu() {
        quitApp()
    }

    private func quitApp() {
        allowTermination = true
        prepareForTermination()
        NSApp.terminate(nil)
    }
}
