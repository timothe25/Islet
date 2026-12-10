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
    override var canBecomeMain: Bool { false }
}

/// Root view of the panel. Reports pointer movement through a tracking area
/// (no global mouse polling) and swallows clicks that land outside the island.
final class NotchContainerView: NSView {
    var islandRect: () -> NSRect = { .zero }
    var onPointerUpdate: (() -> Void)?
    var onClickOutsideIsland: (() -> Void)?
    var isOpen: () -> Bool = { false }

    private var trackingArea: NSTrackingArea?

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
        return super.hitTest(point)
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
