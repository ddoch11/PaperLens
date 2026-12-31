import AppKit
import SwiftUI
import PaperLensCore

/// The text of a note while it is written. Return begins a new line. (A `TextField` takes Return for the end of typing
/// and selects the whole note, and the next letter replaces all of it.) As tall as its text: the list of notes scrolls.
struct NoteField: NSViewRepresentable {
    @Binding var text: String
    let prompt: String
    /// Give it the keyboard. `onFocus(true)` says that it has it.
    let begin: Bool
    let onFocus: (Bool) -> Void

    final class Field: NSTextView, NSTextStorageDelegate {
        static let look: [NSAttributedString.Key: Any] = {
            let lines = NSMutableParagraphStyle()
            lines.lineSpacing = 4
            // Hangul alone would make a lower line than Latin letters.
            lines.minimumLineHeight = 16
            lines.lineBreakStrategy = .standard // between words in Korean, too
            return [.font: NSFont.systemFont(ofSize: 13.5), .foregroundColor: PL.textNS, .paragraphStyle: lines]
        }()

        var prompt = "" { didSet { if prompt != oldValue { needsDisplay = true; setAccessibilityPlaceholderValue(prompt) } } }
        var onEdit: (String) -> Void = { _ in }
        var onFocus: (Bool) -> Void = { _ in }
        private var filling = false

        /// The text as it is stored, not typed.
        func fill(_ text: String) {
            filling = true
            textStorage?.setAttributedString(NSAttributedString(string: text, attributes: Self.look))
            typingAttributes = Self.look
            filling = false
        }

        func height(at width: CGFloat) -> CGFloat {
            guard let textContainer, let layoutManager else { return 0 }
            if textContainer.size.width != width { textContainer.size = NSSize(width: width, height: .greatestFiniteMagnitude) }
            layoutManager.ensureLayout(for: textContainer)
            return layoutManager.usedRect(for: textContainer).height.rounded()
        }

        /// What is typed or pasted looks like the rest.
        func textStorage(_ storage: NSTextStorage, willProcessEditing edited: NSTextStorageEditActions, range: NSRange, changeInLength: Int) {
            if edited.contains(.editedCharacters) { storage.addAttributes(Self.look, range: range) }
        }

        /// With every key, a Hangul syllable still being put together included.
        func textStorage(_ storage: NSTextStorage, didProcessEditing edited: NSTextStorageEditActions, range: NSRange, changeInLength: Int) {
            guard edited.contains(.editedCharacters) else { return }
            invalidateIntrinsicContentSize()
            needsDisplay = true
            if !filling { onEdit(storage.string) }
        }

        /// A new line at the end of a long list of notes: the field has just grown below the edge.
        override func setFrameSize(_ size: NSSize) {
            let taller = size.height > frame.height
            super.setFrameSize(size)
            if taller, window?.firstResponder === self { scrollRangeToVisible(selectedRange()) }
        }

        override func draw(_ dirtyRect: NSRect) {
            super.draw(dirtyRect)
            guard string.isEmpty else { return }
            prompt.draw(at: textContainerOrigin, withAttributes: Self.look.merging([.foregroundColor: PL.subtleNS]) { $1 })
        }

        override func becomeFirstResponder() -> Bool {
            guard super.becomeFirstResponder() else { return false }
            DispatchQueue.main.async { [weak self] in self?.onFocus(true) }
            return true
        }

        override func resignFirstResponder() -> Bool {
            setSelectedRange(NSRange(location: selectedRange().upperBound, length: 0))
            guard super.resignFirstResponder() else { return false }
            // ⌘Z later on must not reach into a note that was left.
            undoManager?.removeAllActions()
            DispatchQueue.main.async { [weak self] in self?.onFocus(false) }
            return true
        }

        override func cancelOperation(_ sender: Any?) { window?.makeFirstResponder(nil) }
        override func insertTab(_ sender: Any?) { window?.selectNextKeyView(self) }
        override func insertBacktab(_ sender: Any?) { window?.selectPreviousKeyView(self) }
        /// A PDF dropped here is a paper to add, not its path to write down.
        override var acceptableDragTypes: [NSPasteboard.PasteboardType] { [.string] }
    }

    func makeNSView(context: Context) -> Field {
        let field = Field(usingTextLayoutManager: false)
        field.drawsBackground = false
        field.isRichText = false
        field.usesFontPanel = false
        field.allowsUndo = true
        field.isVerticallyResizable = false
        field.textContainerInset = .zero
        field.textContainer?.lineFragmentPadding = 0
        field.textContainer?.widthTracksTextView = true
        field.fill(text)
        field.textStorage?.delegate = field
        return field
    }

    func updateNSView(_ field: Field, context: Context) {
        field.prompt = prompt
        field.onFocus = onFocus
        field.onEdit = { if text != $0 { text = $0 } }
        // Changed elsewhere. Never while a syllable is being put together.
        if field.string != text, !field.hasMarkedText() { field.fill(text) }
        if begin { DispatchQueue.main.async { if field.window?.firstResponder !== field { field.window?.makeFirstResponder(field) } } }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView field: Field, context: Context) -> CGSize? {
        guard let width = proposal.width, width > 0, width.isFinite else { return nil }
        return CGSize(width: width, height: field.height(at: width))
    }
}
