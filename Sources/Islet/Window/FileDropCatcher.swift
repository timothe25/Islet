import AppKit

/// Reads the files carried by a drag (Finder hands out file reference URLs: they come back
/// resolved). Folders count as files.
enum FileDrag {
    static let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]

    static func urls(on pasteboard: NSPasteboard) -> [URL] {
        (pasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL]) ?? []
    }

    static func carriesFiles(_ pasteboard: NSPasteboard) -> Bool {
        pasteboard.canReadObject(forClasses: [NSURL.self], options: options)
    }
}

/// Invisible window that receives files dropped on the island.
///
/// The island's own panel lives in a window-server space above the lock screen (see
/// `SkyLight`), and the window server never routes drag and drop to windows there: files
/// dropped on the island were silently refused. This catcher stays in the regular spaces
/// and is only on screen while a file drag is in progress, over the island and a margin
/// around the notch (the island's panel then lets drags through).
@MainActor
final class FileDropCatcher {
    private let panel: NSPanel
    private let view = DropView()

    var onTargeted: ((Bool) -> Void)? {
        get { view.onTargeted }
        set { view.onTargeted = newValue }
    }
    var onDrop: (([URL]) -> Bool)? {
        get { view.onDrop }
        set { view.onDrop = newValue }
    }

    init(level: NSWindow.Level) {
        panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: true)
        panel.isFloatingPanel = true
        panel.isOpaque = false
        // Not fully transparent: the window server lets events (and drags) through pixels
        // with zero alpha. 0.4 % black over the menu bar is invisible.
        panel.backgroundColor = NSColor(white: 0, alpha: 0.004)
        panel.hasShadow = false
        panel.level = level
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.animationBehavior = .none
        panel.isExcludedFromWindowsMenu = true
        panel.contentView = view
    }

    var isShown: Bool { panel.isVisible }

    func show(over frame: NSRect) {
        if panel.frame != frame { panel.setFrame(frame, display: false) }
        if !panel.isVisible { panel.orderFrontRegardless() }
    }

    func hide() {
        guard panel.isVisible else { return }
        view.reset()
        panel.orderOut(nil)
    }

    private final class DropView: NSView {
        var onTargeted: ((Bool) -> Void)?
        var onDrop: (([URL]) -> Bool)?
        private var targeted = false

        override init(frame: NSRect) {
            super.init(frame: frame)
            registerForDraggedTypes([.fileURL])
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        func reset() { setTargeted(false) }

        private func setTargeted(_ value: Bool) {
            guard value != targeted else { return }
            targeted = value
            onTargeted?(value)
        }

        override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
            guard FileDrag.carriesFiles(sender.draggingPasteboard) else { return [] }
            setTargeted(true)
            return .copy
        }

        override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { targeted ? .copy : [] }
        override func draggingExited(_ sender: NSDraggingInfo?) { setTargeted(false) }
        override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool { targeted }

        override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
            let urls = FileDrag.urls(on: sender.draggingPasteboard)
            setTargeted(false)
            return onDrop?(urls) ?? false
        }
    }
}
