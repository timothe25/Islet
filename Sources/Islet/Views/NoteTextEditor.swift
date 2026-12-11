import AppKit
import SwiftUI

/// Lets the SwiftUI toolbar act on the text view (checklist button).
@MainActor
final class TextNoteController: ObservableObject {
    fileprivate weak var textView: NoteTextView?

    /// Turns the current line into a checklist item, or back into plain text.
    func toggleChecklist() {
        guard let textView else { return }
        let string = textView.string as NSString
        if textView.window?.firstResponder !== textView {
            // Not editing yet: start a new checklist item at the end of the note.
            textView.onFocus()
            textView.window?.makeFirstResponder(textView)
            let end = string.length
            let needsBreak = end > 0 && string.character(at: end - 1) != 0x0A
            textView.insertText((needsBreak ? "\n" : "") + NoteText.unchecked + " ",
                                replacementRange: NSRange(location: end, length: 0))
            return
        }
        let lineRange = string.lineRange(for: NSRange(location: textView.selectedRange().location, length: 0))
        let line = string.substring(with: lineRange)
        let replaced: (range: NSRange, with: String)
        if let marker = NoteText.markers.first(where: { line.hasPrefix($0 + " ") }) {
            let markerRange = NSRange(location: lineRange.location, length: (marker as NSString).length + 1)
            replaced = marker == NoteText.bullet ? (markerRange, NoteText.unchecked + " ") : (markerRange, "")
        } else {
            replaced = (NSRange(location: lineRange.location, length: 0), NoteText.unchecked + " ")
        }
        textView.insertText(replaced.with, replacementRange: replaced.range)
    }
}

/// Text note editor: the first line is the title, "- " starts a bulleted list and "[] " a
/// checklist (click a circle to tick it). Plain text underneath, so it copies anywhere.
struct NoteTextEditor: View {
    var text: String
    var accent: Color
    var wantsFocus: Bool
    var controller: TextNoteController
    var onChange: (String) -> Void
    var onFocus: () -> Void
    var onFocusConsumed: () -> Void
    var onEscape: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        if SnapshotMode.isActive {
            snapshotText
        } else {
            Representable(text: text, accent: NSColor(accent), dark: scheme == .dark, wantsFocus: wantsFocus,
                          controller: controller, onChange: onChange, onFocus: onFocus,
                          onFocusConsumed: onFocusConsumed, onEscape: onEscape)
        }
    }

    /// ImageRenderer can't draw an NSTextView: a SwiftUI approximation for snapshots.
    private var snapshotText: some View {
        let lines = text.components(separatedBy: "\n")
        return VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                HStack(spacing: 6) {
                    if line.hasPrefix(NoteText.unchecked + " ") || line.hasPrefix(NoteText.checked + " ") {
                        let checked = line.hasPrefix(NoteText.checked)
                        Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 13))
                            .foregroundStyle(checked ? accent : Color.primary.opacity(0.4))
                    }
                    let content = NoteText.stripMarker(line)
                    Text(line.hasPrefix(NoteText.bullet + " ") ? "•  " + content : content)
                        .font(index == 0 ? .system(size: 15, weight: .bold) : .system(size: 12.5))
                        .foregroundStyle(line.hasPrefix(NoteText.checked) ? Color.primary.opacity(0.4) : .primary)
                        .strikethrough(line.hasPrefix(NoteText.checked))
                }
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private struct Representable: NSViewRepresentable {
        var text: String
        var accent: NSColor
        var dark: Bool
        var wantsFocus: Bool
        var controller: TextNoteController
        var onChange: (String) -> Void
        var onFocus: () -> Void
        var onFocusConsumed: () -> Void
        var onEscape: () -> Void

        func makeCoordinator() -> Coordinator { Coordinator() }

        func makeNSView(context: Context) -> NSScrollView {
            let storage = NSTextStorage()
            let layout = NoteLayoutManager()
            storage.addLayoutManager(layout)
            let container = NSTextContainer(containerSize: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
            container.widthTracksTextView = true
            container.lineFragmentPadding = 4
            layout.addTextContainer(container)

            let textView = NoteTextView(frame: .zero, textContainer: container)
            textView.isVerticallyResizable = true
            textView.isHorizontallyResizable = false
            textView.autoresizingMask = [.width]
            textView.minSize = .zero
            textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
            textView.drawsBackground = false
            textView.isRichText = true
            textView.importsGraphics = false
            textView.allowsImageEditing = false
            textView.allowsUndo = true
            textView.usesFontPanel = false
            textView.isAutomaticLinkDetectionEnabled = false
            textView.textContainerInset = NSSize(width: 7, height: 9)
            textView.focusRingType = .none
            // Text can be dragged in, but files dropped on the island go to the shelf.
            textView.unregisterDraggedTypes()
            textView.registerForDraggedTypes([.string])

            let coordinator = context.coordinator
            coordinator.textView = textView
            coordinator.layout = layout
            storage.delegate = coordinator
            textView.delegate = coordinator
            controller.textView = textView

            let scroll = NSScrollView()
            scroll.drawsBackground = false
            scroll.borderType = .noBorder
            scroll.hasVerticalScroller = true
            scroll.autohidesScrollers = true
            scroll.scrollerStyle = .overlay
            scroll.verticalScrollElasticity = .allowed
            scroll.documentView = textView

            apply(to: coordinator)
            textView.string = text
            coordinator.updateTypingAttributes()
            return scroll
        }

        func updateNSView(_ scroll: NSScrollView, context: Context) {
            let coordinator = context.coordinator
            controller.textView = coordinator.textView
            apply(to: coordinator)
            // Outside changes only (e.g. a restored note); never while the user types.
            if let textView = coordinator.textView, textView.string != text, textView.window?.firstResponder !== textView {
                textView.string = text
            }
        }

        private func apply(to coordinator: Coordinator) {
            coordinator.onChange = onChange
            coordinator.onEscape = onEscape
            coordinator.textView?.onFocus = onFocus
            coordinator.textView?.onEscape = onEscape
            coordinator.setPalette(dark: dark, accent: accent)
            if wantsFocus && !coordinator.focusScheduled {
                coordinator.focusScheduled = true
                // Once the island has started opening and the view is in its window.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                    coordinator.focusScheduled = false
                    guard let textView = coordinator.textView, textView.window != nil else { return }
                    onFocus()
                    textView.window?.makeFirstResponder(textView)
                    textView.setSelectedRange(NSRange(location: (textView.string as NSString).length, length: 0))
                    onFocusConsumed()
                }
            }
        }
    }

    // MARK: - Coordinator

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate, NSTextStorageDelegate {
        weak var textView: NoteTextView?
        weak var layout: NoteLayoutManager?
        var onChange: (String) -> Void = { _ in }
        var onEscape: () -> Void = {}
        var focusScheduled = false
        private var dark = true
        private var accent: NSColor = .systemBlue
        private var configured = false

        func setPalette(dark: Bool, accent: NSColor) {
            guard !configured || dark != self.dark || accent != self.accent else { return }
            configured = true
            self.dark = dark
            self.accent = accent
            layout?.accent = accent
            layout?.dark = dark
            textView?.insertionPointColor = accent
            textView?.selectedTextAttributes = [.backgroundColor: accent.withAlphaComponent(0.3)]
            if let storage = textView?.textStorage {
                storage.beginEditing()
                restyle(storage)
                storage.endEditing()
            }
            updateTypingAttributes()
            textView?.needsDisplay = true
        }

        private var titleFont: NSFont { .systemFont(ofSize: 15, weight: .bold) }
        private var bodyFont: NSFont { .systemFont(ofSize: 12.5) }
        private var primary: NSColor { dark ? NSColor(white: 1, alpha: 0.93) : NSColor(white: 0, alpha: 0.85) }
        private var secondary: NSColor { dark ? NSColor(white: 1, alpha: 0.4) : NSColor(white: 0, alpha: 0.38) }

        private func paragraph(spacingBefore: CGFloat = 0, after: CGFloat = 2) -> NSParagraphStyle {
            let style = NSMutableParagraphStyle()
            style.lineSpacing = 1.5
            style.paragraphSpacing = after
            style.paragraphSpacingBefore = spacingBefore
            return style
        }

        private var titleAttributes: [NSAttributedString.Key: Any] {
            [.font: titleFont, .foregroundColor: primary, .paragraphStyle: paragraph(after: 5)]
        }

        private var bodyAttributes: [NSAttributedString.Key: Any] {
            [.font: bodyFont, .foregroundColor: primary, .paragraphStyle: paragraph()]
        }

        /// Restyles everything: notes are short, and this keeps the rules in one place.
        func restyle(_ storage: NSTextStorage) {
            let string = storage.string as NSString
            let full = NSRange(location: 0, length: string.length)
            guard full.length > 0 else { return }
            storage.setAttributes(bodyAttributes, range: full)
            var index = 0
            string.enumerateSubstrings(in: full, options: [.byLines, .substringNotRequired]) { [self] _, line, enclosing, _ in
                if index == 0 { storage.addAttributes(titleAttributes, range: enclosing) }
                index += 1
                let text = string.substring(with: line)
                guard let marker = NoteText.markers.first(where: { text.hasPrefix($0 + " ") }) else { return }
                let markerRange = NSRange(location: line.location, length: (marker as NSString).length)
                if marker == NoteText.bullet {
                    storage.addAttributes([.foregroundColor: secondary], range: markerRange)
                } else {
                    // The circle is drawn by the layout manager; the character only reserves room.
                    storage.addAttributes([.foregroundColor: NSColor.clear, .kern: 6], range: markerRange)
                }
                if marker == NoteText.checked {
                    let start = min(NSMaxRange(markerRange) + 1, NSMaxRange(line))
                    let content = NSRange(location: start, length: NSMaxRange(line) - start)
                    storage.addAttributes([.foregroundColor: secondary,
                                           .strikethroughStyle: NSUnderlineStyle.single.rawValue,
                                           .strikethroughColor: secondary], range: content)
                }
            }
        }

        // Before AppKit fixes the attributes: the checklist characters then still get the
        // fallback font that can draw them (restyling afterwards would strip it, leaving
        // them without a glyph or a position).
        nonisolated func textStorage(_ textStorage: NSTextStorage, willProcessEditing editedMask: NSTextStorageEditActions,
                                     range editedRange: NSRange, changeInLength delta: Int) {
            guard editedMask.contains(.editedCharacters) else { return }
            MainActor.assumeIsolated { restyle(textStorage) }
        }

        func textDidChange(_ notification: Notification) {
            guard let textView else { return }
            onChange(textView.string)
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            updateTypingAttributes()
        }

        func updateTypingAttributes() {
            guard let textView else { return }
            let string = textView.string as NSString
            let location = min(textView.selectedRange().location, string.length)
            let firstLineEnd = string.lineRange(for: NSRange(location: 0, length: 0)).upperBound
            let onTitle = string.length == 0 || location < firstLineEnd
                || (location == string.length && !string.substring(to: location).contains("\n"))
            textView.typingAttributes = onTitle ? titleAttributes : bodyAttributes
        }

        func textView(_ textView: NSTextView, shouldChangeTextIn range: NSRange, replacementString text: String?) -> Bool {
            // "- " or "* " → bullet, "[] " → checklist item, at the start of a line.
            guard text == " ", range.length == 0 else { return true }
            let string = textView.string as NSString
            let lineStart = string.lineRange(for: NSRange(location: range.location, length: 0)).location
            let prefix = string.substring(with: NSRange(location: lineStart, length: range.location - lineStart))
            let marker: String
            switch prefix {
            case "-", "*": marker = NoteText.bullet
            case "[]", "[ ]": marker = NoteText.unchecked
            case "[x]", "[X]": marker = NoteText.checked
            default: return true
            }
            textView.insertText(marker + " ", replacementRange: NSRange(location: lineStart, length: (prefix as NSString).length))
            return false
        }

        func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            if selector == #selector(NSResponder.cancelOperation(_:)) {
                onEscape()
                return true
            }
            guard selector == #selector(NSResponder.insertNewline(_:)) else { return false }
            // Lists continue on Return; Return on an empty item ends the list.
            let string = textView.string as NSString
            let selection = textView.selectedRange()
            let lineRange = string.lineRange(for: NSRange(location: selection.location, length: 0))
            let line = string.substring(with: lineRange).trimmingCharacters(in: .newlines)
            guard let marker = NoteText.markers.first(where: { line.hasPrefix($0 + " ") }) else { return false }
            let content = line.dropFirst(marker.count + 1)
            if content.trimmingCharacters(in: .whitespaces).isEmpty {
                textView.insertText("", replacementRange: NSRange(location: lineRange.location, length: (line as NSString).length))
            } else {
                let next = marker == NoteText.bullet ? NoteText.bullet : NoteText.unchecked
                textView.insertText("\n" + next + " ", replacementRange: selection)
            }
            return true
        }
    }
}

// MARK: - AppKit pieces

/// Draws checklist circles over their (invisible) marker characters.
final class NoteLayoutManager: NSLayoutManager {
    var accent: NSColor = .systemBlue
    var dark = true

    override func drawGlyphs(forGlyphRange glyphsToShow: NSRange, at origin: NSPoint) {
        super.drawGlyphs(forGlyphRange: glyphsToShow, at: origin)
        guard let storage = textStorage, let container = textContainers.first else { return }
        let string = storage.string as NSString
        let characters = characterRange(forGlyphRange: glyphsToShow, actualGlyphRange: nil)
        let unchecked = (NoteText.unchecked as NSString).character(at: 0)
        let checked = (NoteText.checked as NSString).character(at: 0)
        var index = characters.location
        while index < NSMaxRange(characters) {
            let character = string.character(at: index)
            if character == unchecked || character == checked,
               index == 0 || string.character(at: index - 1) == 0x0A {
                let glyphs = glyphRange(forCharacterRange: NSRange(location: index, length: 1), actualCharacterRange: nil)
                let line = lineFragmentUsedRect(forGlyphAt: glyphs.location, effectiveRange: nil)
                let glyphRect = boundingRect(forGlyphRange: glyphs, in: container)
                let size: CGFloat = 14
                let rect = NSRect(x: origin.x + glyphRect.minX + 1, y: origin.y + line.midY - size / 2 - 0.5,
                                  width: size, height: size)
                draw(checked: character == checked, in: rect)
            }
            index += 1
        }
    }

    private func draw(checked: Bool, in rect: NSRect) {
        let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .regular)
            .applying(NSImage.SymbolConfiguration(paletteColors: checked
                ? [.white, accent]
                : [NSColor(white: dark ? 1 : 0, alpha: 0.35)]))
        guard let image = NSImage(systemSymbolName: checked ? "checkmark.circle.fill" : "circle",
                                  accessibilityDescription: nil)?.withSymbolConfiguration(config) else { return }
        let fitted = NSRect(x: rect.midX - image.size.width / 2, y: rect.midY - image.size.height / 2,
                            width: image.size.width, height: image.size.height)
        image.draw(in: fitted, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }
}

/// Text view inside the non-activating island: asks for keyboard focus on click, ticks
/// checklist circles, and handles the editing shortcuts itself (Islet has no Edit menu).
final class NoteTextView: NSTextView {
    var onFocus: () -> Void = {}
    var onEscape: () -> Void = {}

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        if let index = checkboxIndex(at: convert(event.locationInWindow, from: nil)) {
            toggleCheckbox(at: index)
            return
        }
        if window?.isKeyWindow != true || window?.firstResponder !== self {
            onFocus()
            window?.makeFirstResponder(self)
        }
        super.mouseDown(with: event)
    }

    private func checkboxIndex(at point: NSPoint) -> Int? {
        guard let layoutManager, let textContainer else { return nil }
        let string = self.string as NSString
        let local = NSPoint(x: point.x - textContainerOrigin.x, y: point.y - textContainerOrigin.y)
        let glyph = layoutManager.glyphIndex(for: local, in: textContainer, fractionOfDistanceThroughGlyph: nil)
        let index = layoutManager.characterIndexForGlyph(at: glyph)
        guard index < string.length else { return nil }
        let character = string.substring(with: NSRange(location: index, length: 1))
        guard character == NoteText.unchecked || character == NoteText.checked,
              index == 0 || string.character(at: index - 1) == 0x0A else { return nil }
        let rect = layoutManager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: textContainer)
        return rect.insetBy(dx: -5, dy: -3).contains(local) ? index : nil
    }

    private func toggleCheckbox(at index: Int) {
        let range = NSRange(location: index, length: 1)
        let current = (string as NSString).substring(with: range)
        let next = current == NoteText.checked ? NoteText.unchecked : NoteText.checked
        guard shouldChangeText(in: range, replacementString: next) else { return }
        textStorage?.replaceCharacters(in: range, with: next)
        didChangeText()
        if next == NoteText.checked {
            NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
        }
    }

    override func cancelOperation(_ sender: Any?) { onEscape() }

    // Pasted text comes in plain, styled by the note's own rules.
    override var readablePasteboardTypes: [NSPasteboard.PasteboardType] { [.string] }
    override func paste(_ sender: Any?) { pasteAsPlainText(sender) }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard window?.firstResponder === self else { return super.performKeyEquivalent(with: event) }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard flags.contains(.command), let key = event.charactersIgnoringModifiers?.lowercased() else {
            return super.performKeyEquivalent(with: event)
        }
        switch key {
        case "c": copy(nil)
        case "x": cut(nil)
        case "v": paste(nil)
        case "a": selectAll(nil)
        case "z": flags.contains(.shift) ? undoManager?.redo() : undoManager?.undo()
        default: return super.performKeyEquivalent(with: event)
        }
        return true
    }
}
