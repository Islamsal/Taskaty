import AppKit
import TaskatyCore

/// Owns the persistent monochrome macOS menu bar `NSStatusItem` and dropdown menu.
/// Taskaty stays alive in the background even when the main window is closed, and is
/// only exited when the user selects **Quit Taskaty** (`⌘Q`) here (or in the app menu).
@MainActor
public final class MenuBarController: NSObject, NSMenuDelegate {
    private let store: TaskStore
    private let onOpenMainWindow: () -> Void
    private let onNewTask: () -> Void
    private let onToggleDynamicIsland: () -> Void
    private let isIslandExpanded: () -> Bool
    private let onQuit: () -> Void

    private var statusItem: NSStatusItem?
    private let menu = NSMenu()
    private let statusHeaderItem = NSMenuItem(title: "Taskaty", action: nil, keyEquivalent: "")
    private let islandToggleItem = NSMenuItem(title: "Show Dynamic Island", action: #selector(handleToggleIsland), keyEquivalent: "")

    public init(
        store: TaskStore,
        onOpenMainWindow: @escaping () -> Void,
        onNewTask: @escaping () -> Void,
        onToggleDynamicIsland: @escaping () -> Void,
        isIslandExpanded: @escaping () -> Bool,
        onQuit: @escaping () -> Void
    ) {
        self.store = store
        self.onOpenMainWindow = onOpenMainWindow
        self.onNewTask = onNewTask
        self.onToggleDynamicIsland = onToggleDynamicIsland
        self.isIslandExpanded = isIslandExpanded
        self.onQuit = onQuit
        super.init()
    }

    public func install() {
        guard statusItem == nil else { return }

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            button.image = Self.makeTemplateIcon()
            button.imagePosition = .imageOnly
            button.toolTip = "Taskaty"
            button.setAccessibilityLabel("Taskaty Menu")
        }

        buildMenu()
        item.menu = menu
        self.statusItem = item
    }

    public func uninstall() {
        if let statusItem {
            NSStatusBar.system.removeStatusItem(statusItem)
            self.statusItem = nil
        }
    }

    private func buildMenu() {
        menu.delegate = self
        menu.autoenablesItems = false
        menu.removeAllItems()

        statusHeaderItem.isEnabled = false
        menu.addItem(statusHeaderItem)

        menu.addItem(.separator())

        let openItem = NSMenuItem(title: "Open Taskaty", action: #selector(handleOpenMainWindow), keyEquivalent: "o")
        openItem.keyEquivalentModifierMask = [.command]
        openItem.target = self
        menu.addItem(openItem)

        let newTaskItem = NSMenuItem(title: "New Task", action: #selector(handleNewTask), keyEquivalent: "n")
        newTaskItem.keyEquivalentModifierMask = [.command]
        newTaskItem.target = self
        menu.addItem(newTaskItem)

        islandToggleItem.target = self
        menu.addItem(islandToggleItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "Quit Taskaty", action: #selector(handleQuit), keyEquivalent: "q")
        quitItem.keyEquivalentModifierMask = [.command]
        quitItem.target = self
        menu.addItem(quitItem)
    }

    // MARK: - NSMenuDelegate

    public func menuNeedsUpdate(_ menu: NSMenu) {
        let completed = store.completedTaskCount
        let total = store.totalTaskCount
        if total == 0 {
            statusHeaderItem.title = "Taskaty — All clear today"
        } else {
            statusHeaderItem.title = "Taskaty — \(completed) of \(total) completed"
        }
        islandToggleItem.title = isIslandExpanded() ? "Hide Dynamic Island" : "Show Dynamic Island"
    }

    // MARK: - Actions

    @objc private func handleOpenMainWindow() {
        onOpenMainWindow()
    }

    @objc private func handleNewTask() {
        onNewTask()
    }

    @objc private func handleToggleIsland() {
        onToggleDynamicIsland()
    }

    @objc private func handleQuit() {
        onQuit()
    }

    // MARK: - Custom Crisp Monochrome Template Icon (Check-Circle)

    private static func makeTemplateIcon() -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: false) { rect in
            NSColor.labelColor.setStroke()

            // Crisp outer circle
            let circleRect = rect.insetBy(dx: 2.25, dy: 2.25)
            let circlePath = NSBezierPath(ovalIn: circleRect)
            circlePath.lineWidth = 1.5
            circlePath.stroke()

            // Precision checkmark inside
            let check = NSBezierPath()
            check.move(to: NSPoint(x: 6.1, y: 8.9))
            check.line(to: NSPoint(x: 8.2, y: 6.8))
            check.line(to: NSPoint(x: 12.1, y: 11.1))
            check.lineWidth = 1.55
            check.lineCapStyle = .round
            check.lineJoinStyle = .round
            check.stroke()

            return true
        }
        image.isTemplate = true
        return image
    }
}
