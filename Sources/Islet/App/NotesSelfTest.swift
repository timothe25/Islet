#if DEBUG
import AppKit
import Carbon.HIToolbox
import SwiftUI

/// Developer check of the Notes tab in the real app (debug builds only), without touching
/// the mouse or the user's notes: events are sent straight to the island's window, and
/// each step is captured with `screencapture -l` (run it from a terminal that may record
/// the screen).
///   Islet.app/Contents/MacOS/Islet --notes-selftest /tmp/notes-test
@MainActor
enum NotesSelfTest {
    static func run(vm: NotchViewModel, output: URL) {
        try? FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.5))
            guard let window = NSApp.windows.first(where: { $0 is NotchPanel }) else { return say("no panel") }

            // Quick-note shortcut, through Carbon as a real key press would arrive.
            pressHotKey()
            try? await Task.sleep(for: .milliseconds(700))
            say("hotkey 1 → status:", vm.status, "tab:", vm.tab, "composing:", vm.isComposing,
                "responder:", window.firstResponder.map { "\(Swift.type(of: $0))" } ?? "nil", "notes:", vm.notes.notes.count)
            await shot(window, output, "00-quicknote")
            pressHotKey()
            try? await Task.sleep(for: .milliseconds(700))
            say("hotkey 2 → status:", vm.status, "composing:", vm.isComposing, "notes:", vm.notes.notes.count)

            vm.debugKeepOpen = true
            vm.open(tab: .notes)
            try? await Task.sleep(for: .seconds(1))
            await shot(window, output, "01-empty")

            // Text: title, a bullet list and a checklist typed as a user would.
            vm.notes.create(.text)
            try? await Task.sleep(for: .milliseconds(500))
            say("key window:", window.isKeyWindow, "responder:", String(describing: window.firstResponder))
            for line in ["Soutenance", "- slides", "- démo", "", "[] imprimer", "relire", ""] {
                type(line, in: window)
                key("\r", code: 36, in: window)
            }
            type("Fin", in: window)
            try? await Task.sleep(for: .milliseconds(400))
            say("text:", vm.notes.selected?.text.debugDescription ?? "nil")
            await shot(window, output, "02-text")

            // Tick the first checkbox.
            if let textView = find(NoteTextView.self, in: window.contentView),
               let index = (textView.string as NSString).range(of: NoteText.unchecked).location as Int?,
               index != NSNotFound, let layout = textView.layoutManager, let container = textView.textContainer {
                let glyph = layout.glyphIndexForCharacter(at: index)
                var rect = layout.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container)
                rect.origin.x += textView.textContainerOrigin.x
                rect.origin.y += textView.textContainerOrigin.y
                click(textView.convert(NSPoint(x: rect.midX, y: rect.midY), to: nil), in: window)
            }
            try? await Task.sleep(for: .milliseconds(400))
            say("after tick:", vm.notes.selected?.text.debugDescription ?? "nil")
            await shot(window, output, "03-ticked")

            // Sketch.
            vm.notes.create(.sketch)
            try? await Task.sleep(for: .milliseconds(600))
            guard let canvas = find(SketchCanvasView.self, in: window.contentView) else { return say("no canvas") }
            func at(_ x: CGFloat, _ y: CGFloat) -> NSPoint { canvas.convert(NSPoint(x: x, y: canvas.bounds.height - y), to: nil) }

            // A handwritten squiggle.
            await drag((0...50).map { i -> NSPoint in
                let t = CGFloat(i) / 50
                return at(30 + 120 * t, 50 + sin(t * .pi * 4) * 14)
            }, in: window)
            // A wobbly hand-drawn box, held at the end: it should straighten into a rectangle.
            let box: [NSPoint] = [at(40, 100), at(95, 98), at(150, 101), at(152, 140), at(149, 178), at(95, 180), at(38, 177), at(41, 138), at(42, 104)]
            await drag(interpolate(box), in: window, hold: 0.8)
            // A rough circle, held.
            await drag((0...40).map { i -> NSPoint in
                let a = CGFloat(i) / 40 * 2 * .pi
                return at(260 + cos(a) * 46 + sin(a * 3) * 2, 140 + sin(a) * 34)
            }, in: window, hold: 0.8)
            // Arrow with the shape tool, in red.
            vm.notes.mode = .shape
            vm.notes.shapeTool = .arrow
            vm.notes.color = .red
            try? await Task.sleep(for: .milliseconds(200))
            await drag(interpolate([at(160, 140), at(205, 140)]), in: window)
            // Highlighter.
            vm.notes.mode = .highlighter
            vm.notes.color = .yellow
            try? await Task.sleep(for: .milliseconds(200))
            await drag(interpolate([at(28, 22), at(160, 24)]), in: window)
            try? await Task.sleep(for: .milliseconds(500))
            say("strokes:", vm.notes.selected?.strokes.map(\.tool.rawValue) ?? [])
            await shot(window, output, "04-sketch")

            // Erase the squiggle, then undo.
            vm.notes.mode = .eraser
            try? await Task.sleep(for: .milliseconds(200))
            await drag(interpolate([at(60, 30), at(60, 75)]), in: window)
            try? await Task.sleep(for: .milliseconds(400))
            say("after erase:", vm.notes.selected?.strokes.count ?? -1)
            await shot(window, output, "05-erased")
            let flags: NSEvent.ModifierFlags = [.command]
            key("z", code: 6, flags: flags, in: window)
            try? await Task.sleep(for: .milliseconds(400))
            say("after undo:", vm.notes.selected?.strokes.count ?? -1)
            await shot(window, output, "06-undone")

            // "More" button, first click on a panel that isn't key.
            vm.endComposing()
            try? await Task.sleep(for: .milliseconds(500))
            let canvasFrame = canvas.convert(canvas.bounds, to: nil)
            say("panel key before click:", window.isKeyWindow)
            click(NSPoint(x: canvasFrame.maxX - 11, y: canvasFrame.maxY + 7 + 12), in: window)
            try? await Task.sleep(for: .milliseconds(600))
            await shot(window, output, "06b-more")
            click(NSPoint(x: canvasFrame.maxX - 11, y: canvasFrame.maxY + 7 + 12), in: window)
            try? await Task.sleep(for: .milliseconds(500))


            // Clicks on empty space inside the open island must be kept by the island
            // (falling through would count as a click outside and close it).
            if let content = window.contentView {
                let frame = content.bounds
                let island = vm.islandFrameSize
                let probes: [(String, NSPoint)] = [
                    ("under the list", NSPoint(x: frame.midX - island.width / 2 + 60, y: frame.maxY - island.height + 22)),
                    ("bottom margin", NSPoint(x: frame.midX, y: frame.maxY - island.height + 6)),
                    ("outside", NSPoint(x: frame.midX, y: frame.maxY - island.height - 20)),
                ]
                var holes = 0, total = 0
                for x in stride(from: frame.midX - island.width / 2 + 16, to: frame.midX + island.width / 2 - 16, by: 12) {
                    for y in stride(from: frame.maxY - island.height + 4, to: frame.maxY - 4, by: 12) {
                        total += 1
                        if content.hitTest(content.convert(NSPoint(x: x, y: y), to: content.superview)) == nil { holes += 1 }
                    }
                }
                say("hit grid inside island: \(holes)/\(total) points fall through")
                for (name, point) in probes {
                    let hit = content.hitTest(content.convert(point, to: content.superview))
                    say("hit", name, "→", hit.map { "\(Swift.type(of: $0))" } ?? "nil (falls through)")
                }
            }

            // Files dropped on the island (AppKit drag destination).
            func dragViews(_ view: NSView, _ out: inout [String]) {
                if !view.registeredDraggedTypes.isEmpty { out.append("\(Swift.type(of: view)): \(view.registeredDraggedTypes.map(\.rawValue))") }
                view.subviews.forEach { dragViews($0, &out) }
            }
            var registered: [String] = []
            if let content = window.contentView { dragViews(content, &registered) }
            say("drag destinations:", registered)
            let dropped = output.appendingPathComponent("drop-test.txt")
            try? "x".write(to: dropped, atomically: true, encoding: .utf8)
            if let container = window.contentView {
                let info = FakeDrag(urls: [dropped], window: window)
                let entered = container.draggingEntered(info)
                say("drop entered:", entered.rawValue, "tab:", vm.tab, "status:", vm.status)
                try? await Task.sleep(for: .milliseconds(500))
                let ok = container.performDragOperation(info)
                say("drop performed:", ok, "shelf:", vm.shelf.items.map(\.name), "targeted:", vm.isDropTargeted)
                await shot(window, output, "07-shelf-drop")
            }

            // Tab switches must not resize the window mid-animation.
            vm.tab = .home
            try? await Task.sleep(for: .milliseconds(800))
            let before = window.frame
            withAnimation(.islandOpen) { vm.tab = .notes }
            try? await Task.sleep(for: .milliseconds(60))
            let during = window.frame
            try? await Task.sleep(for: .milliseconds(900))
            say("window frame home→notes:", before.size, during.size, window.frame.size)

            // Choreography: close, pre-warm (pointer over the notch), open, tab switch.
            vm.debugKeepOpen = false
            vm.close()
            for i in 0..<4 { await quickShot(window, output, "08-close-\(i)") }
            try? await Task.sleep(for: .seconds(1))
            await shot(window, output, "09-closed")
            vm.pointerChanged(inside: true)
            try? await Task.sleep(for: .milliseconds(500))
            await shot(window, output, "10-peek-prewarmed")
            vm.open(tab: .notes)
            for i in 0..<4 { await quickShot(window, output, "11-open-\(i)") }
            vm.debugKeepOpen = true
            try? await Task.sleep(for: .milliseconds(600))
            vm.tab = .home
            try? await Task.sleep(for: .milliseconds(700))
            withAnimation(.islandOpen) { vm.tab = .notes }
            for i in 0..<3 { await quickShot(window, output, "12-stretch-\(i)") }
            vm.pointerChanged(inside: false)

            vm.notes.mode = .pen
            vm.notes.color = .ink
            try? await Task.sleep(for: .milliseconds(300))
            if let png = InkGeometry.png(vm.notes.selected?.strokes ?? []) {
                try? png.write(to: output.appendingPathComponent("07-export.png"))
            }
            // Persistence round trip, in a temporary file.
            let file = output.appendingPathComponent("Notes-roundtrip.json")
            try? FileManager.default.removeItem(at: file)
            let saved = NotesStore(fileURL: file)
            for note in vm.notes.notes {
                let copy = saved.create(note.kind)
                saved.updateText(copy.id, note.text)
                saved.updateStrokes(copy.id, note.strokes)
            }
            saved.flush()
            let loaded = NotesStore(fileURL: file)
            let same = zip(saved.notes, loaded.notes).allSatisfy { a, b in
                a.id == b.id && a.text == b.text && a.strokes.count == b.strokes.count
                    && zip(a.strokes, b.strokes).allSatisfy { $0.points.count == $1.points.count && $0.tool == $1.tool }
            }
            let attributes = try? FileManager.default.attributesOfItem(atPath: file.path)
            let size = attributes?[.size] as? Int ?? -1
            let mode = attributes?[.posixPermissions] as? Int ?? -1
            say("roundtrip:", loaded.notes.count == saved.notes.count && same ? "OK" : "MISMATCH",
                "notes:", loaded.notes.count, "bytes:", size, "mode:", String(mode, radix: 8))
            say("done")
            NSApp.terminate(nil)
        }
    }

    /// Minimal dragging info carrying file URLs.
    private final class FakeDrag: NSObject, NSDraggingInfo {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("islet.selftest.drag"))
        let window: NSWindow
        init(urls: [URL], window: NSWindow) {
            self.window = window
            pasteboard.clearContents()
            pasteboard.writeObjects(urls as [NSURL])
        }
        var draggingDestinationWindow: NSWindow? { window }
        var draggingSourceOperationMask: NSDragOperation { .copy }
        var draggingLocation: NSPoint { .zero }
        var draggedImageLocation: NSPoint { .zero }
        var draggedImage: NSImage? { nil }
        var draggingPasteboard: NSPasteboard { pasteboard }
        var draggingSource: Any? { nil }
        var draggingSequenceNumber: Int { 1 }
        func slideDraggedImage(to screenPoint: NSPoint) {}
        var draggingFormation: NSDraggingFormation = .default
        var animatesToDestination = false
        var numberOfValidItemsForDrop = 1
        func enumerateDraggingItems(options enumOpts: NSDraggingItemEnumerationOptions = [], for view: NSView?,
                                    classes classArray: [AnyClass], searchOptions: [NSPasteboard.ReadingOptionKey: Any] = [:],
                                    using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
        var springLoadingHighlight: NSSpringLoadingHighlight { .none }
        func resetSpringLoading() {}
    }

    private static func pressHotKey() {
        var event: EventRef?
        CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kEventHotKeyPressed), 0, EventAttributes(kEventAttributeNone), &event)
        guard let event else { return say("no carbon event") }
        var id = EventHotKeyID(signature: OSType(0x4953_4C54), id: 1)
        SetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                          MemoryLayout<EventHotKeyID>.size, &id)
        SendEventToEventTarget(event, GetApplicationEventTarget())
        ReleaseEvent(event)
    }

    private static func say(_ items: Any...) {
        FileHandle.standardError.write((items.map { "\($0)" }.joined(separator: " ") + "\n").data(using: .utf8)!)
    }

    // MARK: Events

    private static func type(_ text: String, in window: NSWindow) {
        for character in text {
            let string = String(character)
            for kind in [NSEvent.EventType.keyDown, .keyUp] {
                guard let event = NSEvent.keyEvent(with: kind, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                   windowNumber: window.windowNumber, context: nil, characters: string,
                                                   charactersIgnoringModifiers: string, isARepeat: false, keyCode: 0) else { continue }
                window.sendEvent(event)
            }
        }
    }

    private static func key(_ characters: String, code: UInt16, flags: NSEvent.ModifierFlags = [], in window: NSWindow) {
        guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                                           windowNumber: window.windowNumber, context: nil, characters: characters,
                                           charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code) else { return }
        if flags.contains(.command) {
            if !window.performKeyEquivalent(with: event) { window.sendEvent(event) }
        } else {
            window.sendEvent(event)
        }
    }

    private static func mouse(_ type: NSEvent.EventType, _ point: NSPoint, in window: NSWindow) {
        guard let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                             windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                                             pressure: type == .leftMouseUp ? 0 : 1) else { return }
        // Through the queue, like real events (AppKit's tracking loops read it).
        NSApp.postEvent(event, atStart: false)
    }

    private static func click(_ point: NSPoint, in window: NSWindow) {
        say("click at", point, "hit:", String(describing: window.contentView?.hitTest(point).map { Swift.type(of: $0) }))
        mouse(.leftMouseDown, point, in: window)
        mouse(.leftMouseUp, point, in: window)
    }

    private static func drag(_ points: [NSPoint], in window: NSWindow, hold: Double = 0) async {
        guard let first = points.first, let last = points.last else { return }
        mouse(.leftMouseDown, first, in: window)
        for point in points.dropFirst() {
            mouse(.leftMouseDragged, point, in: window)
            try? await Task.sleep(for: .milliseconds(8))
        }
        if hold > 0 { try? await Task.sleep(for: .seconds(hold)) }
        mouse(.leftMouseUp, last, in: window)
        try? await Task.sleep(for: .milliseconds(150))
    }

    private static func interpolate(_ points: [NSPoint]) -> [NSPoint] {
        guard points.count > 1 else { return points }
        var out: [NSPoint] = [points[0]]
        for i in 1..<points.count {
            let a = points[i - 1], b = points[i]
            let steps = max(1, Int(hypot(b.x - a.x, b.y - a.y) / 4))
            for s in 1...steps {
                let t = CGFloat(s) / CGFloat(steps)
                out.append(NSPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t))
            }
        }
        return out
    }

    private static func find<T: NSView>(_ type: T.Type, in view: NSView?) -> T? {
        guard let view else { return nil }
        if let match = view as? T { return match }
        for subview in view.subviews { if let match = find(type, in: subview) { return match } }
        return nil
    }

    private static func quickShot(_ window: NSWindow, _ output: URL, _ name: String) async {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        process.arguments = ["-x", "-o", "-l\(window.windowNumber)", output.appendingPathComponent("\(name).png").path]
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            process.terminationHandler = { _ in done.resume() }
            do { try process.run() } catch { done.resume() }
        }
    }

    private static func shot(_ window: NSWindow, _ output: URL, _ name: String) async {
        try? await Task.sleep(for: .milliseconds(350))
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        process.arguments = ["-x", "-o", "-l\(window.windowNumber)", output.appendingPathComponent("\(name).png").path]
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            process.terminationHandler = { _ in done.resume() }
            do { try process.run() } catch { done.resume() }
        }
        say("shot", name)
    }
}
#endif
