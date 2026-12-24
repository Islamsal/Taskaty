import AppKit

/// Borderless, non-activating floating panel anchored above the menu bar / status bar level
/// so the Dynamic Island stays aligned right over the hardware cutout across all Spaces and
/// full-screen apps without stealing keyboard focus during hover or task completion.
public final class DynamicIslandPanel: NSPanel {
    /// Controls whether the panel may become key (only enabled while inline quick-add input is active).
    public var allowsKeyboardInput: Bool = false

    public init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        self.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        self.isOpaque = false
        self.backgroundColor = .clear
        self.hasShadow = false
        self.hidesOnDeactivate = false
        self.acceptsMouseMovedEvents = true
        self.ignoresMouseEvents = false
        self.isMovable = false
        self.isMovableByWindowBackground = false
        self.isReleasedWhenClosed = false
        self.titleVisibility = .hidden
        self.titlebarAppearsTransparent = true
        self.animationBehavior = .none
    }

    /// Prevent AppKit from pushing the panel down below the menu bar / hardware camera area.
    /// Without this override, `setFrame` gets clamped below `safeAreaInsets.top` (e.g. `40pt` on M5 Pro).
    public override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        return frameRect
    }

    public override var canBecomeKey: Bool {
        allowsKeyboardInput
    }

    public override var canBecomeMain: Bool {
        false
    }
}

/// Transparent root container view owning a native `NSTrackingArea` for zero-permission
/// hover detection (`.activeAlways` + `.inVisibleRect`) across all macOS Spaces.
public final class DynamicIslandTrackingContainerView: NSView {
    public var onMouseEntered: (() -> Void)?
    public var onMouseExited: (() -> Void)?
    private var trackingAreaRef: NSTrackingArea?

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    public override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        onMouseEntered?()
    }

    public override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        onMouseExited?()
    }

    public override var acceptsFirstResponder: Bool {
        false
    }

    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }
}
