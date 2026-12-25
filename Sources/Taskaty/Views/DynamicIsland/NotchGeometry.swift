import AppKit
import CoreGraphics

/// Identifies the physical top-edge cutout class of the active Mac display
/// so hover triggers, collapsed cues, and safe zones feel native on every Mac.
public enum DeviceCutoutProfile: String, Equatable, Sendable {
    /// Compact Dynamic Island cutout (e.g. MacBook Pro M5 Pro: `59 × 40pt`).
    case dynamicIsland
    /// Wide camera housing notch (e.g. MacBook Pro M1–M4: `~180–200pt`).
    case wideNotch
    /// Non-notch MacBook or external monitor (`safeAreaInsets.top == 0`).
    case noCutout
}

/// Computes exact physical notch / Dynamic Island cutout metrics, device-specific hover zones,
/// and transparent floating panel frames for any Mac display.
public struct NotchGeometry: Equatable, Sendable {
    public let screenFrame: NSRect
    public let safeAreaTop: CGFloat
    public let cutoutRect: NSRect
    public let hasHardwareCutout: Bool
    /// `true` when the cutout is a compact Dynamic Island (e.g. M5 Pro's `59pt` width)
    /// rather than a wide M1–M4 notch (`~180–200pt`).
    public let isDynamicIslandStyle: Bool
    /// Corner radius for the floating card housing.
    public let bottomCornerRadius: CGFloat
    /// Preferred visual width of the floating `"Tasks for Today"` card (excluding shadow gutter).
    public let expandedCardWidth: CGFloat
    /// Preferred transparent left/right margin reserved inside the panel for floating drop shadow & ring bloom.
    public let horizontalShadowGutter: CGFloat
    /// Transparent bottom margin reserved inside the panel so the bottom edge, ring & shadow never clip.
    public let bottomShadowGutter: CGFloat

    /// Explicit hardware cutout profile for this screen.
    public var deviceProfile: DeviceCutoutProfile {
        guard hasHardwareCutout else { return .noCutout }
        return cutoutRect.width < 120 ? .dynamicIsland : .wideNotch
    }

    /// Center X of the physical cutout (or screen center on non-notch displays).
    public var anchorCenterX: CGFloat {
        hasHardwareCutout ? cutoutRect.midX : screenFrame.midX
    }

    /// Top Y edge where the panel anchors (flush to `screenFrame.maxY` on ALL displays
    /// so the transparent mouse-tracking bridge starts right over the physical camera pill).
    public var anchorTopY: CGFloat {
        screenFrame.maxY
    }

    /// Invisible top bridge height between `screenFrame.maxY` and the top edge of the floating card.
    public var topBridgeHeight: CGFloat {
        hasHardwareCutout ? (safeAreaTop + 10) : 16
    }

    /// Effective horizontal shadow gutter scaled down gracefully on narrow/portrait displays (< 424pt).
    public var effectiveHorizontalGutter: CGFloat {
        let maxPanelW = expandedPanelWidth
        let maxGutter = max(8, (maxPanelW - 260) * 0.5)
        return min(horizontalShadowGutter, maxGutter)
    }

    /// Effective visual width of the floating card that always fits cleanly inside `expandedPanelWidth`.
    public var effectiveCardWidth: CGFloat {
        let available = max(240, expandedPanelWidth - (effectiveHorizontalGutter * 2))
        return min(expandedCardWidth, available)
    }

    /// Generous device-specific hover activation zone in global screen coordinates
    /// (bottom-left origin matching `NSEvent.mouseLocation` and `NSScreen.frame`).
    /// Approaching the camera pill or top center from ANY direction hits cleanly on the first try.
    public var hoverTriggerRect: NSRect {
        let width: CGFloat
        let height: CGFloat

        switch deviceProfile {
        case .dynamicIsland:
            // M5 Pro (59×40pt): 156×54pt generous zone around the full camera pill + side/bottom cushion.
            width = max(cutoutRect.width + 80, 156)
            height = safeAreaTop + 14
        case .wideNotch:
            // M1–M4 Pro/Max (~180–200pt): full notch width + side/bottom cushion.
            width = cutoutRect.width + 28
            height = safeAreaTop + 10
        case .noCutout:
            // Non-notch MacBook Air / external monitor: clean top-center zone.
            width = 164
            height = 40
        }

        let clampedWidth = min(width, max(96, screenFrame.width - 16))
        let originX = anchorCenterX - (clampedWidth * 0.5)
        let originY = anchorTopY - height
        return NSRect(x: round(originX), y: round(originY), width: round(clampedWidth), height: round(height))
    }

    /// Tight click-hit rect while collapsed (in top-left panel coordinates inside `collapsedFrame`).
    /// Ensures clicks on neighboring menu bar items & underlying app toolbars pass straight through.
    public var collapsedLocalHitRect: NSRect {
        let frame = collapsedFrame
        switch deviceProfile {
        case .dynamicIsland, .wideNotch:
            let w = min(frame.width, cutoutRect.width + 16)
            let h = min(frame.height, safeAreaTop + 10)
            return NSRect(x: (frame.width - w) * 0.5, y: 0, width: w, height: h)
        case .noCutout:
            let w: CGFloat = 76
            let h: CGFloat = 28
            return NSRect(x: (frame.width - w) * 0.5, y: 4, width: w, height: h)
        }
    }

    /// Collapsed panel frame matching `hoverTriggerRect` so touch taps and visual cues align cleanly.
    public var collapsedFrame: NSRect {
        hoverTriggerRect
    }

    /// Total width of the expanded transparent `NSPanel` (floating card + left/right shadow gutters).
    public var expandedPanelWidth: CGFloat {
        let maxAvailableWidth = max(260, screenFrame.width - 16)
        return min(expandedCardWidth + (horizontalShadowGutter * 2), maxAvailableWidth)
    }

    /// Expanded transparent `NSPanel` frame anchored flush to `screenFrame.maxY`.
    public func expandedFrame(cardHeight: CGFloat) -> NSRect {
        let totalWidth = expandedPanelWidth
        let desiredHeight = topBridgeHeight + cardHeight + bottomShadowGutter
        let maxAvailableHeight = max(200, screenFrame.height - 24)
        let clampedHeight = min(max(desiredHeight, topBridgeHeight + 120 + bottomShadowGutter), maxAvailableHeight)

        let idealOriginX = anchorCenterX - (totalWidth * 0.5)
        let minOriginX = screenFrame.minX + 8
        let maxOriginX = screenFrame.maxX - totalWidth - 8
        let originX = min(max(idealOriginX, minOriginX), max(minOriginX, maxOriginX))
        let originY = anchorTopY - clampedHeight

        return NSRect(
            x: round(originX),
            y: round(originY),
            width: round(totalWidth),
            height: round(clampedHeight)
        )
    }

    /// Returns the floating card's visual rect inside global screen coordinates.
    public func expandedCardScreenRect(for expandedPanelFrame: NSRect) -> NSRect {
        let gutter = effectiveHorizontalGutter
        let cardX = expandedPanelFrame.minX + gutter
        let cardW = max(0, expandedPanelFrame.width - (gutter * 2))
        let cardTop = expandedPanelFrame.maxY - topBridgeHeight
        let cardH = max(0, expandedPanelFrame.height - topBridgeHeight - bottomShadowGutter)
        return NSRect(x: cardX, y: cardTop - cardH, width: cardW, height: cardH)
    }

    /// Continuous safe zone uniting `hoverTriggerRect`, the floating card, and the full vertical
    /// bridge connecting them — zero dead gap anywhere when moving from camera pill into card,
    /// and clamped to `screenFrame.maxY` so stacked vertical monitors never bleed across displays.
    public func isPointInExpandedSafeZone(_ screenPoint: NSPoint, expandedPanelFrame: NSRect) -> Bool {
        guard screenPoint.y <= screenFrame.maxY else {
            return false
        }

        let rawTrigger = hoverTriggerRect.insetBy(dx: -14, dy: -8)
        let triggerMaxY = min(rawTrigger.maxY, screenFrame.maxY)
        let paddedTrigger = NSRect(
            x: rawTrigger.minX,
            y: rawTrigger.minY,
            width: rawTrigger.width,
            height: max(0, triggerMaxY - rawTrigger.minY)
        )
        if paddedTrigger.contains(screenPoint) {
            return true
        }

        let cardRect = expandedCardScreenRect(for: expandedPanelFrame)
        let paddedCard = cardRect.insetBy(dx: -14, dy: -14)
        if paddedCard.contains(screenPoint) {
            return true
        }

        // Seamless bridge spanning from top of trigger down to top of card.
        let bridgeWidth = max(paddedTrigger.width, paddedCard.width)
        let bridgeBottom = min(paddedTrigger.minY, paddedCard.maxY)
        let bridgeTop = min(max(paddedTrigger.maxY, paddedCard.maxY), screenFrame.maxY)
        let bridgeRect = NSRect(
            x: anchorCenterX - (bridgeWidth * 0.5),
            y: bridgeBottom,
            width: bridgeWidth,
            height: max(0, bridgeTop - bridgeBottom)
        )
        return bridgeRect.contains(screenPoint)
    }

    /// Back-compatible helper expecting full content height including top bridge + shadow gutter.
    public func expandedFrame(contentHeight: CGFloat) -> NSRect {
        let cardHeight = max(120, contentHeight - topBridgeHeight - bottomShadowGutter)
        return expandedFrame(cardHeight: cardHeight)
    }

    /// Legacy ear-radius shim kept for source compatibility (`0` — true floating box has no black ears).
    public var earRadius: CGFloat { 0 }

    /// Top inset shim matching `topBridgeHeight`.
    public var expandedTopContentInset: CGFloat { topBridgeHeight }

    /// Pure factory for computing geometry from raw `NSScreen` metrics (unit-testable).
    public static func compute(
        screenFrame: NSRect,
        safeAreaTop: CGFloat,
        auxiliaryTopLeft: NSRect?,
        auxiliaryTopRight: NSRect?,
        expandedCardWidth: CGFloat = 356,
        horizontalShadowGutter: CGFloat = 34,
        bottomShadowGutter: CGFloat = 36,
        bottomCornerRadius: CGFloat = 21
    ) -> NotchGeometry {
        let hasTopInset = safeAreaTop > 0

        if hasTopInset,
           let left = auxiliaryTopLeft,
           let right = auxiliaryTopRight,
           left.width > 0,
           right.width > 0 {
            let cutoutMinX = left.maxX
            let cutoutMaxX = right.minX
            let rawWidth = cutoutMaxX - cutoutMinX

            if rawWidth > 8 && rawWidth < (screenFrame.width * 0.5) {
                let cutoutRect = NSRect(
                    x: cutoutMinX,
                    y: screenFrame.maxY - safeAreaTop,
                    width: rawWidth,
                    height: safeAreaTop
                )
                return NotchGeometry(
                    screenFrame: screenFrame,
                    safeAreaTop: safeAreaTop,
                    cutoutRect: cutoutRect,
                    hasHardwareCutout: true,
                    isDynamicIslandStyle: rawWidth < 120,
                    bottomCornerRadius: bottomCornerRadius,
                    expandedCardWidth: expandedCardWidth,
                    horizontalShadowGutter: horizontalShadowGutter,
                    bottomShadowGutter: bottomShadowGutter
                )
            }
        }

        if hasTopInset {
            let estimatedWidth: CGFloat = 180
            let cutoutRect = NSRect(
                x: screenFrame.midX - estimatedWidth * 0.5,
                y: screenFrame.maxY - safeAreaTop,
                width: estimatedWidth,
                height: safeAreaTop
            )
            return NotchGeometry(
                screenFrame: screenFrame,
                safeAreaTop: safeAreaTop,
                cutoutRect: cutoutRect,
                hasHardwareCutout: true,
                isDynamicIslandStyle: false,
                bottomCornerRadius: bottomCornerRadius,
                expandedCardWidth: expandedCardWidth,
                horizontalShadowGutter: horizontalShadowGutter,
                bottomShadowGutter: bottomShadowGutter
            )
        }

        return NotchGeometry(
            screenFrame: screenFrame,
            safeAreaTop: 0,
            cutoutRect: .zero,
            hasHardwareCutout: false,
            isDynamicIslandStyle: false,
            bottomCornerRadius: bottomCornerRadius,
            expandedCardWidth: expandedCardWidth,
            horizontalShadowGutter: horizontalShadowGutter,
            bottomShadowGutter: bottomShadowGutter
        )
    }

    /// Computes geometry for the given `NSScreen` (or `nil` if no screens are currently attached).
    @MainActor
    public static func currentOrNil(for screen: NSScreen? = nil) -> NotchGeometry? {
        guard let target = screen ?? preferredScreen() else {
            return nil
        }

        if #available(macOS 12.0, *) {
            return compute(
                screenFrame: target.frame,
                safeAreaTop: target.safeAreaInsets.top,
                auxiliaryTopLeft: target.auxiliaryTopLeftArea,
                auxiliaryTopRight: target.auxiliaryTopRightArea
            )
        } else {
            return compute(
                screenFrame: target.frame,
                safeAreaTop: 0,
                auxiliaryTopLeft: nil,
                auxiliaryTopRight: nil
            )
        }
    }

    /// Computes geometry for the given `NSScreen` (falling back to M5 Pro metrics only when
    /// running headless/without attached displays, e.g. offscreen snapshot rendering).
    @MainActor
    public static func current(for screen: NSScreen? = nil) -> NotchGeometry {
        currentOrNil(for: screen) ?? compute(
            screenFrame: NSRect(x: 0, y: 0, width: 1512, height: 993),
            safeAreaTop: 40,
            auxiliaryTopLeft: NSRect(x: 0, y: 953, width: 726.5, height: 40),
            auxiliaryTopRight: NSRect(x: 785.5, y: 953, width: 726.5, height: 40)
        )
    }

    /// Chooses the built-in notch/island display if present, otherwise the screen under
    /// the mouse cursor, `NSScreen.main`, or the first connected display.
    @MainActor
    public static func preferredScreen() -> NSScreen? {
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return nil }

        if #available(macOS 12.0, *),
           let cutoutScreen = screens.first(where: { $0.safeAreaInsets.top > 0 }) {
            return cutoutScreen
        }

        let mouseLocation = NSEvent.mouseLocation
        if let pointerScreen = screens.first(where: { $0.frame.contains(mouseLocation) }) {
            return pointerScreen
        }

        return NSScreen.main ?? screens.first
    }
}
