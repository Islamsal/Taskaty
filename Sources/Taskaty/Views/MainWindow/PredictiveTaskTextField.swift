import AppKit
import SwiftUI
import TaskatyCore

// MARK: - Predictive Inline Ghost-Text Field (AppKit-Backed, RTL & IME Safe)

/// Borderless single-line AppKit text field with pixel-aligned inline ghost completion shadow
/// and deterministic `Tab` / `→` (or `←` in RTL) / `Esc` / `Return` keyboard handling.
/// Shared across the Main Window composer and the Dynamic Island Quick-Add bar.
public struct PredictiveTaskTextField: NSViewRepresentable {
    @Environment(\.layoutDirection) private var layoutDirection

    @Binding public var text: String
    public var placeholder: String
    public var prediction: TaskTitlePrediction?
    public var font: NSFont
    public var textColor: NSColor
    public var placeholderColor: NSColor
    public var ghostColor: NSColor
    public var isFocused: Binding<Bool>?
    public var isComposing: Binding<Bool>?
    public var onSubmit: () -> Void
    public var onAcceptPrediction: ((TaskTitlePrediction) -> Void)?
    public var onDismissPrediction: (() -> Void)?
    public var onEscape: (() -> Void)?

    public init(
        text: Binding<String>,
        placeholder: String,
        prediction: TaskTitlePrediction? = nil,
        font: NSFont = .systemFont(ofSize: 13.5, weight: .regular),
        textColor: NSColor = .labelColor,
        placeholderColor: NSColor = .placeholderTextColor,
        ghostColor: NSColor = NSColor.labelColor.withAlphaComponent(0.32),
        isFocused: Binding<Bool>? = nil,
        isComposing: Binding<Bool>? = nil,
        onSubmit: @escaping () -> Void,
        onAcceptPrediction: ((TaskTitlePrediction) -> Void)? = nil,
        onDismissPrediction: (() -> Void)? = nil,
        onEscape: (() -> Void)? = nil
    ) {
        self._text = text
        self.placeholder = placeholder
        self.prediction = prediction
        self.font = font
        self.textColor = textColor
        self.placeholderColor = placeholderColor
        self.ghostColor = ghostColor
        self.isFocused = isFocused
        self.isComposing = isComposing
        self.onSubmit = onSubmit
        self.onAcceptPrediction = onAcceptPrediction
        self.onDismissPrediction = onDismissPrediction
        self.onEscape = onEscape
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    public func makeNSView(context: Context) -> PredictiveTextFieldContainer {
        let isRTL = layoutDirection == .rightToLeft
        let container = PredictiveTextFieldContainer()
        let textField = container.textField
        context.coordinator.container = container
        context.coordinator.isRTL = isRTL

        textField.delegate = context.coordinator
        textField.isBordered = false
        textField.isBezeled = false
        textField.drawsBackground = false
        textField.focusRingType = .none
        textField.lineBreakMode = .byTruncatingTail
        textField.usesSingleLineMode = true
        textField.cell?.isScrollable = true
        textField.cell?.wraps = false
        textField.font = font
        textField.textColor = textColor
        textField.userInterfaceLayoutDirection = isRTL ? .rightToLeft : .leftToRight
        textField.alignment = isRTL ? .right : .left
        textField.stringValue = text
        textField.placeholderAttributedString = makePlaceholderAttributed(isRTL: isRTL)

        container.updateGhost(
            prediction: prediction,
            typedText: text,
            font: font,
            ghostColor: ghostColor,
            isRTL: isRTL
        )
        return container
    }

    public func updateNSView(_ container: PredictiveTextFieldContainer, context: Context) {
        let isRTL = layoutDirection == .rightToLeft
        context.coordinator.parent = self
        context.coordinator.container = container
        context.coordinator.isRTL = isRTL
        let textField = container.textField

        if textField.font != font {
            textField.font = font
        }
        if textField.textColor != textColor {
            textField.textColor = textColor
        }

        let desiredDir: NSUserInterfaceLayoutDirection = isRTL ? .rightToLeft : .leftToRight
        let desiredAlign: NSTextAlignment = isRTL ? .right : .left
        if textField.userInterfaceLayoutDirection != desiredDir {
            textField.userInterfaceLayoutDirection = desiredDir
        }
        if textField.alignment != desiredAlign {
            textField.alignment = desiredAlign
        }

        let desiredPlaceholder = makePlaceholderAttributed(isRTL: isRTL)
        if textField.placeholderAttributedString != desiredPlaceholder {
            textField.placeholderAttributedString = desiredPlaceholder
        }

        // Never overwrite stringValue while an IME composition (marked text) is active!
        let activeEditor = textField.currentEditor() as? NSTextView
        let hasMarked = activeEditor?.hasMarkedText() ?? false
        if !hasMarked && textField.stringValue != text {
            context.coordinator.isUpdatingFromSwiftUI = true
            textField.stringValue = text
            if let editor = textField.currentEditor() as? NSTextView {
                let end = max(0, (editor.string as NSString).length)
                editor.setSelectedRange(NSRange(location: end, length: 0))
            }
            context.coordinator.isUpdatingFromSwiftUI = false
        }

        // Sync requested focus from SwiftUI into AppKit window first responder
        if let requestedFocus = isFocused?.wrappedValue, let window = textField.window {
            let currentlyFocused = isTextFieldFocused(textField, in: window)
            if requestedFocus && !currentlyFocused {
                DispatchQueue.main.async {
                    guard let win = textField.window,
                          win.attachedSheet == nil,
                          NSApp.modalWindow == nil,
                          self.isFocused?.wrappedValue == true else { return }
                    win.makeFirstResponder(textField)
                    if let editor = textField.currentEditor() as? NSTextView {
                        let end = max(0, (editor.string as NSString).length)
                        editor.setSelectedRange(NSRange(location: end, length: 0))
                    }
                }
            } else if !requestedFocus && currentlyFocused {
                DispatchQueue.main.async {
                    guard let win = textField.window,
                          win.attachedSheet == nil,
                          NSApp.modalWindow == nil,
                          self.isFocused?.wrappedValue == false,
                          self.isTextFieldFocused(textField, in: win) else { return }
                    win.makeFirstResponder(nil)
                }
            }
        }

        container.updateGhost(
            prediction: hasMarked ? nil : prediction,
            typedText: text,
            font: font,
            ghostColor: ghostColor,
            isRTL: isRTL
        )
    }

    private func makePlaceholderAttributed(isRTL: Bool) -> NSAttributedString {
        let style = NSMutableParagraphStyle()
        style.alignment = isRTL ? .right : .left
        style.baseWritingDirection = isRTL ? .rightToLeft : .leftToRight
        return NSAttributedString(
            string: placeholder,
            attributes: [
                .font: font,
                .foregroundColor: placeholderColor,
                .paragraphStyle: style
            ]
        )
    }

    private func isTextFieldFocused(_ textField: NSTextField, in window: NSWindow) -> Bool {
        if window.firstResponder === textField { return true }
        if let editor = textField.currentEditor(), window.firstResponder === editor { return true }
        return false
    }

    // MARK: - Coordinator

    @MainActor
    public final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: PredictiveTaskTextField
        weak var container: PredictiveTextFieldContainer?
        var isRTL = false
        var isUpdatingFromSwiftUI = false

        init(parent: PredictiveTaskTextField) {
            self.parent = parent
        }

        public func controlTextDidBeginEditing(_ obj: Notification) {
            if let binding = parent.isFocused, !binding.wrappedValue {
                binding.wrappedValue = true
            }
            refreshGhost(from: obj)
        }

        public func controlTextDidEndEditing(_ obj: Notification) {
            if let binding = parent.isFocused, binding.wrappedValue {
                binding.wrappedValue = false
            }
            if let binding = parent.isComposing, binding.wrappedValue {
                binding.wrappedValue = false
            }
            if let textField = obj.object as? NSTextField {
                container?.updateGhost(
                    prediction: nil,
                    typedText: textField.stringValue,
                    font: parent.font,
                    ghostColor: parent.ghostColor,
                    isRTL: isRTL
                )
            }
        }

        public func controlTextDidChange(_ obj: Notification) {
            guard !isUpdatingFromSwiftUI,
                  let textField = obj.object as? NSTextField else { return }

            let editor = textField.currentEditor() as? NSTextView
            let composing = editor?.hasMarkedText() ?? false
            if let binding = parent.isComposing, binding.wrappedValue != composing {
                binding.wrappedValue = composing
            }

            let newValue = textField.stringValue
            if parent.text != newValue {
                parent.text = newValue
            }
            refreshGhost(from: obj)
        }

        public func control(
            _ control: NSControl,
            textView: NSTextView,
            doCommandBy commandSelector: Selector
        ) -> Bool {
            // Respect active IME / multi-keystroke composition
            if textView.hasMarkedText() {
                if let binding = parent.isComposing, !binding.wrappedValue {
                    binding.wrappedValue = true
                }
                return false
            } else if let binding = parent.isComposing, binding.wrappedValue {
                binding.wrappedValue = false
            }

            let acceptArrowSelector: Selector = isRTL
                ? #selector(NSResponder.moveLeft(_:))
                : #selector(NSResponder.moveRight(_:))

            switch commandSelector {
            case #selector(NSResponder.insertTab(_:)):
                if let prediction = parent.prediction, isValidGhost(prediction, for: textView.string) {
                    accept(prediction, in: textView)
                    return true
                }
                return false

            case acceptArrowSelector:
                let selection = textView.selectedRange()
                let length = (textView.string as NSString).length
                if selection.length == 0,
                   selection.location == length,
                   let prediction = parent.prediction,
                   isValidGhost(prediction, for: textView.string) {
                    accept(prediction, in: textView)
                    return true
                }
                return false

            case #selector(NSResponder.insertNewline(_:)):
                parent.onSubmit()
                return true

            case #selector(NSResponder.cancelOperation(_:)):
                if let prediction = parent.prediction, isValidGhost(prediction, for: textView.string) {
                    parent.onDismissPrediction?()
                    return true
                }
                if let onEscape = parent.onEscape {
                    onEscape()
                    return true
                }
                return false

            default:
                return false
            }
        }

        private func isValidGhost(_ prediction: TaskTitlePrediction, for currentText: String) -> Bool {
            !currentText.isEmpty && !prediction.ghostSuffix.isEmpty
        }

        private func accept(_ prediction: TaskTitlePrediction, in textView: NSTextView) {
            let accepted = prediction.canonicalTitle
            isUpdatingFromSwiftUI = true
            textView.string = accepted
            let end = max(0, (accepted as NSString).length)
            textView.setSelectedRange(NSRange(location: end, length: 0))
            isUpdatingFromSwiftUI = false
            parent.text = accepted
            if let onAccept = parent.onAcceptPrediction {
                onAccept(prediction)
            }
            container?.updateGhost(
                prediction: nil,
                typedText: accepted,
                font: parent.font,
                ghostColor: parent.ghostColor,
                isRTL: isRTL
            )
        }

        private func refreshGhost(from notification: Notification) {
            guard let textField = notification.object as? NSTextField else { return }
            let editor = textField.currentEditor() as? NSTextView
            let composing = editor?.hasMarkedText() ?? false
            container?.updateGhost(
                prediction: composing ? nil : parent.prediction,
                typedText: textField.stringValue,
                font: parent.font,
                ghostColor: parent.ghostColor,
                isRTL: isRTL
            )
        }
    }
}

// MARK: - Container View with Baseline-Aligned Ghost Overlay

/// Hosts the live `NSTextField` and a non-interactive ghost-suffix drawing layer aligned to
/// exact CoreText cell metrics, RTL/LTR writing direction, and horizontal field-editor scroll offset.
public final class PredictiveTextFieldContainer: NSView {
    public let textField = NSTextField(frame: .zero)
    private let ghostOverlay = GhostSuffixOverlayView(frame: .zero)

    public override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = false

        ghostOverlay.wantsLayer = false
        addSubview(ghostOverlay)
        addSubview(textField)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override var intrinsicContentSize: NSSize {
        let height = textField.cell?.cellSize.height ?? 20
        return NSSize(width: NSView.noIntrinsicMetric, height: ceil(height))
    }

    public override func layout() {
        super.layout()
        let cellHeight = ceil(textField.cell?.cellSize.height ?? bounds.height)
        let yOffset = floor((bounds.height - cellHeight) * 0.5)
        let fieldFrame = NSRect(
            x: 0,
            y: yOffset,
            width: bounds.width,
            height: cellHeight
        )
        textField.frame = fieldFrame
        ghostOverlay.frame = fieldFrame
        ghostOverlay.targetTextField = textField
        ghostOverlay.needsDisplay = true
    }

    public func updateGhost(
        prediction: TaskTitlePrediction?,
        typedText: String,
        font: NSFont,
        ghostColor: NSColor,
        isRTL: Bool = false
    ) {
        ghostOverlay.targetTextField = textField
        ghostOverlay.prediction = prediction
        ghostOverlay.typedText = typedText
        ghostOverlay.textFont = font
        ghostOverlay.ghostColor = ghostColor
        ghostOverlay.isRTL = isRTL
        ghostOverlay.needsDisplay = true
    }
}

// MARK: - Non-Interactive Ghost Suffix Renderer

private final class GhostSuffixOverlayView: NSView {
    weak var targetTextField: NSTextField?
    var prediction: TaskTitlePrediction?
    var typedText: String = ""
    var textFont: NSFont = .systemFont(ofSize: 13.5)
    var ghostColor: NSColor = NSColor.labelColor.withAlphaComponent(0.32)
    var isRTL: Bool = false

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)

        // Require an active field editor so ghost text never leaks over an unfocused field
        guard let prediction,
              !prediction.ghostSuffix.isEmpty,
              !typedText.isEmpty,
              let textField = targetTextField,
              let cell = textField.cell,
              let editor = textField.currentEditor() as? NSTextView else {
            return
        }

        // Hide while composing IME / marked text or when caret is not at the end
        if editor.hasMarkedText() { return }
        let selection = editor.selectedRange()
        let len = (editor.string as NSString).length
        if selection.length > 0 || selection.location != len {
            return
        }

        var horizontalScrollOffset: CGFloat = 0
        if let clipView = editor.superview as? NSClipView {
            horizontalScrollOffset = clipView.bounds.origin.x
        }

        let style = NSMutableParagraphStyle()
        style.alignment = isRTL ? .right : .left
        style.baseWritingDirection = isRTL ? .rightToLeft : .leftToRight
        style.lineBreakMode = .byClipping

        let displayPrefix = typedText
        let ghostSuffix = prediction.ghostSuffix
        let fullAttributed = NSMutableAttributedString(
            string: displayPrefix + ghostSuffix,
            attributes: [
                .font: textFont,
                .paragraphStyle: style
            ]
        )
        let prefixLength = (displayPrefix as NSString).length
        let suffixLength = (ghostSuffix as NSString).length

        fullAttributed.addAttribute(
            .foregroundColor,
            value: NSColor.clear,
            range: NSRange(location: 0, length: prefixLength)
        )
        fullAttributed.addAttribute(
            .foregroundColor,
            value: ghostColor,
            range: NSRange(location: prefixLength, length: suffixLength)
        )

        var drawRect = cell.titleRect(forBounds: bounds)
        if isRTL {
            // Keep right edge pinned inside the field bounds for right-aligned RTL drawing
            drawRect.origin.x -= 2
            drawRect.size.width = max(drawRect.width, bounds.width - 2)
        } else {
            drawRect.origin.x += 2 - horizontalScrollOffset
            drawRect.size.width = max(drawRect.width, bounds.width + horizontalScrollOffset + 200)
        }

        NSGraphicsContext.saveGraphicsState()
        bounds.clip()
        fullAttributed.draw(
            with: drawRect,
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        )
        NSGraphicsContext.restoreGraphicsState()
    }
}
