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
/// hover & pointer-move detection (`.activeAlways` + `.inVisibleRect` + `.mouseMoved`)
/// inside a `.nonactivatingPanel`.
///
/// Tightly restricts `hitTest(_:)` so:
/// - While collapsed: ONLY clicks inside the hardware cutout / visible pill are received;
///   clicks on nearby menu bar icons and app toolbars pass cleanly through (`return nil`).
/// - While expanded: ONLY clicks on the floating card or perimeter ring are received;
///   clicks in transparent shadow gutters & top bridge pass straight through.
/// - Perimeter ring clicks route strictly to `onRingClicked`, leaving 100% of interior
///   clicks untouched for SwiftUI controls.
public final class DynamicIslandTrackingContainerView: NSView {
    public var onMouseEntered: (() -> Void)?
    public var onMouseExited: (() -> Void)?
    /// Returns `true` when the floating card is currently interactive/expanded.
    public var isCardExpanded: (() -> Bool)?
    /// Returns `true` strictly when a top-left-origin point lies on the tight collapsed click target.
    public var shouldInterceptCollapsedClick: ((CGPoint) -> Bool)?
    /// Returns `true` strictly when a top-left-origin point lies inside the visible floating card (incl. ring).
    public var isPointInInteractiveCard: ((CGPoint) -> Bool)?
    /// Returns `true` strictly when a top-left-origin point lies on the perimeter ring border.
    public var shouldInterceptRingClick: ((CGPoint) -> Bool)?
    /// Fired on mouse-down when `shouldInterceptRingClick` returned `true`.
    public var onRingClicked: (() -> Void)?

    private var trackingAreaRef: NSTrackingArea?

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    private func topLeftPoint(fromWindowLocation windowPoint: NSPoint) -> CGPoint {
        let local = convert(windowPoint, from: nil)
        return CGPoint(x: local.x, y: bounds.height - local.y)
    }

    private func topLeftPoint(fromSuperviewPoint point: NSPoint) -> CGPoint {
        let local = convert(point, from: superview)
        return CGPoint(x: local.x, y: bounds.height - local.y)
    }

    public override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        onMouseEntered?()
    }

    public override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        onMouseExited?()
    }

    public override func hitTest(_ point: NSPoint) -> NSView? {
        let topLeft = topLeftPoint(fromSuperviewPoint: point)
        let expanded = isCardExpanded?() ?? false

        if !expanded {
            if shouldInterceptCollapsedClick?(topLeft) == true {
                return super.hitTest(point)
            }
            return nil
        }

        if shouldInterceptRingClick?(topLeft) == true {
            return self
        }

        if isPointInInteractiveCard?(topLeft) == false {
            return nil
        }

        return super.hitTest(point)
    }

    public override func mouseDown(with event: NSEvent) {
        let topLeft = topLeftPoint(fromWindowLocation: event.locationInWindow)
        if isCardExpanded?() == true, shouldInterceptRingClick?(topLeft) == true {
            onRingClicked?()
            return
        }
        super.mouseDown(with: event)
    }

    public override var acceptsFirstResponder: Bool {
        false
    }

    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }
}
