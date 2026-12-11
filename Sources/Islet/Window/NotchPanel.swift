import AppKit
import SwiftUI

/// Borderless, transparent, non-activating panel sitting above the menu bar.
/// It never becomes key, so it never steals keyboard focus from the user's app, except
/// while the user is typing a reply in it (`allowsKey`, toggled by the controller).
final class NotchPanel: NSPanel {
    init() {
        super.init(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        isMovable = false
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        animationBehavior = .none
        acceptsMouseMovedEvents = true
        isExcludedFromWindowsMenu = true
    }

    var allowsKey = false

    override var canBecomeKey: Bool { allowsKey }

    /// The island keeps one look whether or not it has the keyboard: as the key window,
    /// Liquid Glass switches to its "active" rendering, much darker, so the island turned
    /// nearly black while typing a note (and after a click once Islet was active).
    /// AppKit asks the window through these (private) hooks; if they ever go away, the
    /// overrides are simply never called.
    @objc func _hasActiveAppearance() -> Bool { false }
    @objc func _hasActiveAppearanceIgnoringKeyFocus() -> Bool { false }
    @objc func _hasKeyAppearance() -> Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Root view of the panel. Reports pointer movement through a tracking area
/// (no global mouse polling) and swallows clicks that land outside the island.
final class NotchContainerView: NSView {
    var islandRect: () -> NSRect = { .zero }
    var onPointerUpdate: (() -> Void)?
    var onClickOutsideIsland: (() -> Void)?
    var isOpen: () -> Bool = { false }
    var onDragTargeted: ((Bool) -> Void)?
    var onDrop: (([URL]) -> Bool)?

    private var trackingArea: NSTrackingArea?
    private var dragTargeted = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        // Files dragged onto the island go to the shelf. Handled here rather than by a
        // SwiftUI drop destination: the pasteboard is read as resolved file URLs (Finder
        // hands out file reference URLs), and this view stays put while the island opens
        // under the pointer.
        registerForDraggedTypes([.fileURL])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func fileURLs(_ info: NSDraggingInfo) -> [URL] { FileDrag.urls(on: info.draggingPasteboard) }

    private func setDragTargeted(_ targeted: Bool) {
        guard targeted != dragTargeted else { return }
        dragTargeted = targeted
        onDragTargeted?(targeted)
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard !fileURLs(sender).isEmpty else { return [] }
        setDragTargeted(true)
        return .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        dragTargeted ? .copy : []
    }

    override func draggingExited(_ sender: NSDraggingInfo?) { setDragTargeted(false) }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool { dragTargeted }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let urls = fileURLs(sender)
        setDragTargeted(false)
        return onDrop?(urls) ?? false
    }

    override func draggingEnded(_ sender: NSDraggingInfo) { setDragTargeted(false) }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) { onPointerUpdate?() }
    override func mouseMoved(with event: NSEvent) { onPointerUpdate?() }
    override func mouseExited(with event: NSEvent) { onPointerUpdate?() }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        guard bounds.contains(local) else { return nil }
        // Outside the island: catch the click only to close an open island; otherwise let
        // it through to whatever is below (the window can be larger than the island).
        guard islandRect().contains(local) else { return isOpen() ? self : nil }
        // Inside the island, SwiftUI returns nil over empty space (margins, gaps between
        // controls). Keep those clicks: falling through to the app below would count as a
        // click outside and close the island. `mouseDown` below ignores them.
        return super.hitTest(point) ?? (isOpen() ? self : nil)
    }

    // Clicks inside the island that SwiftUI doesn't consume bubble up the responder chain
    // to this view: only a click that really lands outside the island closes it.
    override func mouseDown(with event: NSEvent) { closeIfOutside(event) }
    override func rightMouseDown(with event: NSEvent) { closeIfOutside(event) }

    private func closeIfOutside(_ event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if !islandRect().contains(point) { onClickOutsideIsland?() }
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Hosting view that reacts to the very first click (the panel is never key).
final class NotchHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
