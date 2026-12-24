import AppKit
import SwiftUI
import TaskatyCore

// MARK: - Predictive Inline Ghost-Text Field (AppKit-Backed)

/// Borderless single-line AppKit text field with pixel-aligned inline ghost completion shadow
/// and deterministic `Tab` / `→` / `Esc` / `Return` keyboard handling.
/// Shared across the Main Window composer and the Dynamic Island Quick-Add bar.
public struct PredictiveTaskTextField: NSViewRepresentable {
    @Binding public var text: String
    public var placeholder: String
    public var prediction: TaskTitlePrediction?
    public var font: NSFont
    public var textColor: NSColor
    public var placeholderColor: NSColor
    public var ghostColor: NSColor
    public var isFocused: Binding<Bool>?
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
        self.onSubmit = onSubmit
        self.onAcceptPrediction = onAcceptPrediction
        self.onDismissPrediction = onDismissPrediction
        self.onEscape = onEscape
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    public func makeNSView(context: Context) -> PredictiveTextFieldContainer {
        let container = PredictiveTextFieldContainer()
        let textField = container.textField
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
        textField.stringValue = text
        textField.placeholderAttributedString = NSAttributedString(
            string: placeholder,
            attributes: [
                .font: font,
                .foregroundColor: placeholderColor
            ]
        )
        container.updateGhost(
            prediction: prediction,
            typedText: text,
            font: font,
            ghostColor: ghostColor
        )
        return container
    }

    public func updateNSView(_ container: PredictiveTextFieldContainer, context: Context) {
        context.coordinator.parent = self
        let textField = container.textField

        if textField.font != font {
            textField.font = font
        }
        if textField.textColor != textColor {
            textField.textColor = textColor
        }

        let desiredPlaceholder = NSAttributedString(
            string: placeholder,
            attributes: [
                .font: font,
                .foregroundColor: placeholderColor
            ]
        )
        if textField.placeholderAttributedString != desiredPlaceholder {
            textField.placeholderAttributedString = desiredPlaceholder
        }

        if textField.stringValue != text {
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
            prediction: prediction,
            typedText: text,
            font: font,
            ghostColor: ghostColor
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
            if let textField = obj.object as? NSTextField,
               let container = textField.superview as? PredictiveTextFieldContainer {
                container.updateGhost(
                    prediction: nil,
                    typedText: textField.stringValue,
                    font: parent.font,
                    ghostColor: parent.ghostColor
                )
            }
        }

        public func controlTextDidChange(_ obj: Notification) {
            guard !isUpdatingFromSwiftUI,
                  let textField = obj.object as? NSTextField else { return }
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
                return false
            }

            switch commandSelector {
            case #selector(NSResponder.insertTab(_:)):
                if let prediction = parent.prediction, isValidGhost(prediction, for: textView.string) {
                    accept(prediction, in: textView)
                    return true
                }
                return false

            case #selector(NSResponder.moveRight(_:)):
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
            let end = (accepted as NSString).length
            textView.setSelectedRange(NSRange(location: end, length: 0))
            isUpdatingFromSwiftUI = false
            parent.text = accepted
            if let onAccept = parent.onAcceptPrediction {
                onAccept(prediction)
            }
            if let container = textView.enclosingScrollView?.superview?.superview as? PredictiveTextFieldContainer {
                container.updateGhost(
                    prediction: nil,
                    typedText: accepted,
                    font: parent.font,
                    ghostColor: parent.ghostColor
                )
            }
        }

        private func refreshGhost(from notification: Notification) {
            guard let textField = notification.object as? NSTextField,
                  let container = textField.superview as? PredictiveTextFieldContainer else { return }
            container.updateGhost(
                prediction: parent.prediction,
                typedText: textField.stringValue,
                font: parent.font,
                ghostColor: parent.ghostColor
            )
        }
    }
}

// MARK: - Container View with Baseline-Aligned Ghost Overlay

/// Hosts the live `NSTextField` and a non-interactive ghost-suffix drawing layer aligned to
/// exact CoreText cell metrics and horizontal field-editor scroll offset.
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
        // Center single-line field vertically inside SwiftUI's frame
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
        ghostColor: NSColor
    ) {
        ghostOverlay.targetTextField = textField
        ghostOverlay.prediction = prediction
        ghostOverlay.typedText = typedText
        ghostOverlay.textFont = font
        ghostOverlay.ghostColor = ghostColor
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

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)

        guard let prediction,
              !prediction.ghostSuffix.isEmpty,
              !typedText.isEmpty,
              let textField = targetTextField,
              let cell = textField.cell else {
            return
        }

        // Hide while composing IME / marked text or when caret is not at the end
        var horizontalScrollOffset: CGFloat = 0
        if let editor = textField.currentEditor() as? NSTextView {
            if editor.hasMarkedText() { return }
            let selection = editor.selectedRange()
            let len = (editor.string as NSString).length
            if selection.length > 0 || selection.location != len {
                return
            }
            if let clipView = editor.superview as? NSClipView {
                horizontalScrollOffset = clipView.bounds.origin.x
            }
        }

        // Align using the exact attributed string prefix so CoreText kerning matches the field editor
        let displayPrefix = typedText
        let ghostSuffix = prediction.ghostSuffix

        let fullAttributed = NSMutableAttributedString(
            string: displayPrefix + ghostSuffix,
            attributes: [.font: textFont]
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
        // Match AppKit NSTextField single-line field editor horizontal padding (~2pt)
        drawRect.origin.x += 2 - horizontalScrollOffset
        drawRect.size.width = max(drawRect.width, bounds.width + horizontalScrollOffset + 200)

        NSGraphicsContext.saveGraphicsState()
        bounds.clip()
        fullAttributed.draw(
            with: drawRect,
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        )
        NSGraphicsContext.restoreGraphicsState()
    }
}
