import AppKit
import Darwin
import Foundation
import Observation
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
    private static let reopenNotificationName = Notification.Name("com.esodevelops.taskaty.reopen")

    private var launchConfig = LaunchConfiguration.parse()
    private var store: TaskStore?
    private var islandController: DynamicIslandController?
    private var mainWindowController: MainWindowController?
    private var menuBarController: MenuBarController?
    private var singleInstanceLockFD: Int32 = -1
    nonisolated(unsafe) private var reopenObserver: NSObjectProtocol?
    private var isObservingLanguage = false
    private var lastObservedLanguage: AppLanguage?
    nonisolated(unsafe) private var isShuttingDown = false

    deinit {
        isShuttingDown = true
        if let token = reopenObserver {
            DistributedNotificationCenter.default().removeObserver(token)
        }
        if singleInstanceLockFD >= 0 {
            Darwin.close(singleInstanceLockFD)
        }
    }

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

        // Atomic single-instance lock (skipped in isolated --demo mode) preventing mutual-suicide races.
        if !launchConfig.isDemoMode && !acquireSingleInstanceLock() {
            if let bundleId = Bundle.main.bundleIdentifier {
                let currentPID = ProcessInfo.processInfo.processIdentifier
                let existing = NSRunningApplication.runningApplications(withBundleIdentifier: bundleId)
                    .first { $0.processIdentifier != currentPID && !$0.isTerminated }
                existing?.activate(options: [])
            }
            DistributedNotificationCenter.default().postNotificationName(
                Self.reopenNotificationName,
                object: nil,
                userInfo: nil,
                deliverImmediately: true
            )
            NSApp.terminate(nil)
            return
        }

        if !launchConfig.isDemoMode {
            reopenObserver = DistributedNotificationCenter.default().addObserver(
                forName: Self.reopenNotificationName,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.mainWindowController?.showWindow(activating: true)
                }
            }
        }

        let taskStore = setupStore()
        AppIconManager.shared.apply(
            config: taskStore.settings.appIcon,
            persistToBundle: false,
            language: taskStore.settings.language
        )
        setupControllers(store: taskStore)
        installApplicationMenu(language: taskStore.settings.language)
        startLanguageObservation(store: taskStore)

        menuBarController?.install()
        islandController?.show()

        if launchConfig.showIslandOnLaunch {
            islandController?.expand(reason: .manualPreview)
        }

        mainWindowController?.showWindow(activating: true)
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
        cancelOpenPanels()
        return .terminateNow
    }

    public func applicationWillTerminate(_ notification: Notification) {
        isShuttingDown = true
        menuBarController?.uninstall()
        islandController?.prepareForTermination()
        if let token = reopenObserver {
            DistributedNotificationCenter.default().removeObserver(token)
            reopenObserver = nil
        }
        releaseSingleInstanceLock()
    }

    // MARK: - Single-Instance Lock

    private func acquireSingleInstanceLock() -> Bool {
        let lockPath = (NSTemporaryDirectory() as NSString).appendingPathComponent("com.esodevelops.taskaty.instance.lock")
        let fd = Darwin.open(lockPath, O_CREAT | O_RDWR, S_IRUSR | S_IWUSR)
        guard fd >= 0 else { return true }
        if Darwin.lockf(fd, F_TLOCK, 0) == 0 {
            singleInstanceLockFD = fd
            return true
        }
        Darwin.close(fd)
        return false
    }

    private func releaseSingleInstanceLock() {
        if singleInstanceLockFD >= 0 {
            _ = Darwin.lockf(singleInstanceLockFD, F_ULOCK, 0)
            Darwin.close(singleInstanceLockFD)
            singleInstanceLockFD = -1
        }
    }

    private func cancelOpenPanels() {
        for window in NSApp.windows {
            for sheet in window.sheets {
                window.endSheet(sheet, returnCode: .cancel)
            }
            if let openPanel = window as? NSOpenPanel, openPanel.isVisible {
                openPanel.cancel(nil)
            } else if let savePanel = window as? NSSavePanel, savePanel.isVisible {
                savePanel.cancel(nil)
            }
        }
    }

    // MARK: - Setup

    private func setupStore() -> TaskStore {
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
            // Expand Dynamic Island whenever the main window is hidden OR on another Space.
            if !(self.mainWindowController?.isVisibleOnActiveSpace ?? false) {
                self.islandController?.expand(reason: .preMidnightPrompt)
            }
        }

        self.store = taskStore
        return taskStore
    }

    private func setupControllers(store: TaskStore) {
        let windowController = MainWindowController(
            store: store,
            onPreviewDynamicIsland: { [weak self] in
                self?.islandController?.previewPeek()
            }
        )
        self.mainWindowController = windowController

        let island = DynamicIslandController(
            store: store,
            isMainWindowVisible: { [weak windowController] in
                windowController?.isVisibleOnActiveSpace ?? false
            },
            onOpenMainWindow: { [weak windowController] in
                windowController?.showWindow(activating: true)
            }
        )
        self.islandController = island

        self.menuBarController = MenuBarController(
            store: store,
            onOpenMainWindow: { [weak windowController] in
                windowController?.showWindow(activating: true)
            },
            onNewTask: { [weak windowController] in
                windowController?.triggerNewTask()
            },
            onToggleDynamicIsland: { [weak island] in
                island?.toggleExpanded()
            },
            isIslandExpanded: { [weak island] in
                island?.isExpanded ?? false
            },
            onQuit: { [weak self] in
                self?.quitApp()
            }
        )
    }

    private func startLanguageObservation(store: TaskStore) {
        guard !isObservingLanguage, !isShuttingDown else { return }
        isObservingLanguage = true
        lastObservedLanguage = store.settings.language
        observeLanguage(store: store)
    }

    private func observeLanguage(store: TaskStore) {
        guard !isShuttingDown else { return }
        withObservationTracking { [weak self] in
            guard let self, !self.isShuttingDown else { return }
            _ = store.settings.language
        } onChange: { [weak self, weak store] in
            Task { @MainActor [weak self, weak store] in
                guard let self, let store, !self.isShuttingDown else { return }
                let lang = store.settings.language
                if lang != self.lastObservedLanguage {
                    self.lastObservedLanguage = lang
                    self.installApplicationMenu(language: lang)
                }
                self.observeLanguage(store: store)
            }
        }
    }

    private func installApplicationMenu(language: AppLanguage) {
        let isArabic = language == .arabic
        let mainMenu = NSMenu()

        // App menu
        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: isArabic ? "حول Taskaty" : "About Taskaty", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())

        let toggleIsland = NSMenuItem(
            title: isArabic ? "تبديل الجزيرة التفاعلية" : "Toggle Dynamic Island",
            action: #selector(handleToggleIslandMenu),
            keyEquivalent: "d"
        )
        toggleIsland.keyEquivalentModifierMask = [.command, .shift]
        toggleIsland.target = self
        appMenu.addItem(toggleIsland)

        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: isArabic ? "إخفاء Taskaty" : "Hide Taskaty", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let hideOthers = NSMenuItem(
            title: isArabic ? "إخفاء الآخرين" : "Hide Others",
            action: #selector(NSApplication.hideOtherApplications(_:)),
            keyEquivalent: "h"
        )
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(hideOthers)
        appMenu.addItem(.separator())

        let quitItem = NSMenuItem(
            title: isArabic ? "إنهاء Taskaty" : "Quit Taskaty",
            action: #selector(handleQuitMenu),
            keyEquivalent: "q"
        )
        quitItem.keyEquivalentModifierMask = [.command]
        quitItem.target = self
        appMenu.addItem(quitItem)

        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        // File menu
        let fileMenuItem = NSMenuItem()
        let fileMenu = NSMenu(title: isArabic ? "ملف" : "File")

        let newTaskItem = NSMenuItem(
            title: isArabic ? "مهمة جديدة" : "New Task",
            action: #selector(handleNewTaskMenu),
            keyEquivalent: "n"
        )
        newTaskItem.keyEquivalentModifierMask = [.command]
        newTaskItem.target = self
        fileMenu.addItem(newTaskItem)

        let openItem = NSMenuItem(
            title: isArabic ? "فتح Taskaty" : "Open Taskaty",
            action: #selector(handleOpenWindowMenu),
            keyEquivalent: "o"
        )
        openItem.keyEquivalentModifierMask = [.command]
        openItem.target = self
        fileMenu.addItem(openItem)

        fileMenu.addItem(.separator())

        let closeItem = NSMenuItem(
            title: isArabic ? "إخفاء النافذة" : "Hide Window",
            action: #selector(handleCloseWindowMenu),
            keyEquivalent: "w"
        )
        closeItem.keyEquivalentModifierMask = [.command]
        closeItem.target = self
        fileMenu.addItem(closeItem)

        fileMenuItem.submenu = fileMenu
        mainMenu.addItem(fileMenuItem)

        // Edit menu (standard responder selectors for copy/paste/undo inside text fields)
        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: isArabic ? "تحرير" : "Edit")
        editMenu.addItem(withTitle: isArabic ? "تراجع" : "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = NSMenuItem(title: isArabic ? "إعادة" : "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(redo)
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: isArabic ? "قص" : "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: isArabic ? "نسخ" : "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: isArabic ? "لصق" : "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: isArabic ? "تحديد الكل" : "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        // Standard Window menu (⌘M Minimize, ⌃⌘F Full Screen)
        let windowMenuItem = NSMenuItem()
        let windowMenu = NSMenu(title: isArabic ? "نافذة" : "Window")
        windowMenu.addItem(withTitle: isArabic ? "تصغير" : "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        let fullScreenItem = NSMenuItem(
            title: isArabic ? "ملء الشاشة" : "Enter Full Screen",
            action: #selector(NSWindow.toggleFullScreen(_:)),
            keyEquivalent: "f"
        )
        fullScreenItem.keyEquivalentModifierMask = [.command, .control]
        windowMenu.addItem(fullScreenItem)
        windowMenuItem.submenu = windowMenu
        mainMenu.addItem(windowMenuItem)

        NSApp.mainMenu = mainMenu
        NSApp.windowsMenu = windowMenu
    }

    // MARK: - Menu Actions

    @objc private func handleNewTaskMenu() {
        mainWindowController?.triggerNewTask()
    }

    @objc private func handleOpenWindowMenu() {
        mainWindowController?.showWindow(activating: true)
    }

    @objc private func handleCloseWindowMenu() {
        if let keyWindow = NSApp.keyWindow, keyWindow !== mainWindowController?.rawWindow {
            keyWindow.performClose(nil)
        } else {
            mainWindowController?.hideWindow()
        }
    }

    @objc private func handleToggleIslandMenu() {
        islandController?.toggleExpanded()
    }

    @objc private func handleQuitMenu() {
        quitApp()
    }

    private func quitApp() {
        cancelOpenPanels()
        NSApp.terminate(nil)
    }
}
