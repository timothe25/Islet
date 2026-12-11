import AppKit
import SwiftUI

// MARK: - Controller

/// Lets the SwiftUI toolbar drive the canvas (undo, redo, clear, copy) and follow its state.
@MainActor
final class SketchController: ObservableObject {
    @Published fileprivate(set) var canUndo = false
    @Published fileprivate(set) var canRedo = false
    @Published fileprivate(set) var isEmpty = true
    fileprivate weak var canvas: SketchCanvasView?

    func undo() { canvas?.undo() }
    func redo() { canvas?.redo() }
    func clear() { canvas?.clear() }
}

// MARK: - SwiftUI wrapper

/// The drawing surface of a sketch note. Strokes are Core Animation shape layers: while
/// drawing, only the stroke in progress is rebuilt, nothing else is redrawn, and the GPU
/// composites the rest. SwiftUI is not involved during a stroke.
struct SketchCanvas: View {
    var strokes: [InkStroke]
    var mode: SketchMode
    var shapeTool: InkTool
    var color: InkColor
    var width: InkWidth
    var controller: SketchController
    var onChange: ([InkStroke]) -> Void
    var onFocus: () -> Void
    var onEscape: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        if SnapshotMode.isActive {
            // ImageRenderer can't draw AppKit views: same paths, drawn by SwiftUI.
            Canvas { context, size in
                let dot = Color.primary.opacity(scheme == .dark ? 0.13 : 0.16)
                for x in stride(from: CGFloat(8), to: size.width, by: 16) {
                    for y in stride(from: CGFloat(8), to: size.height, by: 16) {
                        context.fill(Path(ellipseIn: CGRect(x: x - 0.9, y: y - 0.9, width: 1.8, height: 1.8)), with: .color(dot))
                    }
                }
                context.withCGContext { InkGeometry.draw(strokes, in: $0, dark: scheme == .dark) }
            }
        } else {
            Representable(strokes: strokes, mode: mode, shapeTool: shapeTool, color: color, width: width,
                          dark: scheme == .dark, controller: controller, onChange: onChange, onFocus: onFocus,
                          onEscape: onEscape)
        }
    }

    private struct Representable: NSViewRepresentable {
        var strokes: [InkStroke]
        var mode: SketchMode
        var shapeTool: InkTool
        var color: InkColor
        var width: InkWidth
        var dark: Bool
        var controller: SketchController
        var onChange: ([InkStroke]) -> Void
        var onFocus: () -> Void
        var onEscape: () -> Void

        func makeNSView(context: Context) -> SketchCanvasView {
            let view = SketchCanvasView(strokes: strokes, dark: dark)
            controller.canvas = view
            view.controller = controller
            view.publishState()
            update(view)
            return view
        }

        func updateNSView(_ view: SketchCanvasView, context: Context) {
            controller.canvas = view
            view.controller = controller
            update(view)
        }

        private func update(_ view: SketchCanvasView) {
            view.mode = mode
            view.shapeTool = shapeTool
            view.color = color
            view.width = width
            view.dark = dark
            view.onChange = onChange
            view.onFocus = onFocus
            view.onEscape = onEscape
        }
    }
}

// MARK: - Canvas

final class SketchCanvasView: NSView {
    var mode: SketchMode = .pen { didSet { if mode != oldValue { modeChanged() } } }
    var shapeTool: InkTool = .arrow
    var color: InkColor = .ink
    var width: InkWidth = .regular
    var dark: Bool { didSet { if dark != oldValue { recolor() } } }
    var onChange: ([InkStroke]) -> Void = { _ in }
    var onFocus: () -> Void = {}
    var onEscape: () -> Void = {}
    weak var controller: SketchController?

    private(set) var strokes: [InkStroke]

    private enum Edit {
        case added([InkStroke])
        /// Strokes and the index each one had.
        case removed([(InkStroke, Int)])
    }
    private var undoStack: [Edit] = []
    private var redoStack: [Edit] = []

    // Layers. `stage` is flipped so that canvas coordinates are top-left based, like the
    // stored points.
    private let stage = CALayer()
    private let grid = CAReplicatorLayer()
    private let gridRow = CAReplicatorLayer()
    private let gridDot = CALayer()
    private let highlights = CALayer()
    private let ink = CALayer()
    private let live = CAShapeLayer()
    private let eraserRing = CAShapeLayer()
    private var layersByID: [UUID: CAShapeLayer] = [:]

    // Gesture state.
    private var livePoints: [InkPoint] = []
    private var liveTool: InkTool = .pen
    private var shapeStart: CGPoint = .zero
    private var shapeEnd: CGPoint = .zero
    private var snapped: InkRecognizer.Result?
    private var holdWork: DispatchWorkItem?
    private var holdAnchor: CGPoint = .zero
    private var erased: [(InkStroke, Int)] = []
    private var lastErasePoint: CGPoint?
    private var drawing = false
    private var trackingArea: NSTrackingArea?

    private static let eraserRadius: CGFloat = 9
    private static let gridSpacing: CGFloat = 16

    init(strokes: [InkStroke], dark: Bool) {
        self.strokes = strokes
        self.dark = dark
        super.init(frame: .zero)
        // Layer-hosting view: AppKit leaves these layers alone.
        layer = CALayer()
        wantsLayer = true
        layer?.masksToBounds = true

        stage.isGeometryFlipped = true
        stage.masksToBounds = true
        layer?.addSublayer(stage)

        gridDot.cornerRadius = 0.9
        gridDot.frame = CGRect(x: Self.gridSpacing / 2 - 0.9, y: Self.gridSpacing / 2 - 0.9, width: 1.8, height: 1.8)
        gridRow.addSublayer(gridDot)
        gridRow.instanceTransform = CATransform3DMakeTranslation(Self.gridSpacing, 0, 0)
        grid.addSublayer(gridRow)
        grid.instanceTransform = CATransform3DMakeTranslation(0, Self.gridSpacing, 0)
        stage.addSublayer(grid)
        stage.addSublayer(highlights)
        stage.addSublayer(ink)

        live.lineCap = .round
        live.lineJoin = .round
        eraserRing.fillColor = nil
        eraserRing.lineWidth = 1.2
        eraserRing.opacity = 0
        eraserRing.path = CGPath(ellipseIn: CGRect(x: -Self.eraserRadius, y: -Self.eraserRadius,
                                                   width: Self.eraserRadius * 2, height: Self.eraserRadius * 2), transform: nil)
        stage.addSublayer(eraserRing)

        withoutActions {
            for stroke in strokes { insertLayer(for: stroke) }
            recolor()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    // MARK: Layout & appearance

    override func layout() {
        super.layout()
        withoutActions {
            stage.frame = bounds
            for container in [highlights, ink] { container.frame = bounds }
            for shape in layersByID.values { shape.frame = bounds }
            if !drawing { live.frame = bounds }
            grid.frame = bounds
            gridRow.frame = bounds
            gridRow.instanceCount = Int(bounds.width / Self.gridSpacing) + 1
            grid.instanceCount = Int(bounds.height / Self.gridSpacing) + 1
        }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        let scale = window?.backingScaleFactor ?? 2
        withoutActions {
            for shape in layersByID.values { shape.contentsScale = scale }
            live.contentsScale = scale
            eraserRing.contentsScale = scale
            gridDot.contentsScale = scale
        }
    }

    private var scale: CGFloat { window?.backingScaleFactor ?? 2 }

    private func recolor() {
        withoutActions {
            gridDot.backgroundColor = NSColor(white: dark ? 1 : 0, alpha: dark ? 0.13 : 0.16).cgColor
            eraserRing.strokeColor = NSColor(white: dark ? 1 : 0, alpha: 0.55).cgColor
            eraserRing.fillColor = NSColor(white: dark ? 1 : 0, alpha: 0.08).cgColor
            for stroke in strokes { style(layersByID[stroke.id], for: stroke) }
        }
    }

    // MARK: Layers

    private func makeLayer(for stroke: InkStroke) -> CAShapeLayer {
        let shape = CAShapeLayer()
        shape.contentsScale = scale
        shape.lineCap = .round
        shape.lineJoin = .round
        shape.frame = bounds
        shape.path = InkGeometry.path(for: stroke)
        style(shape, for: stroke)
        return shape
    }

    private func style(_ shape: CAShapeLayer?, for stroke: InkStroke) {
        guard let shape else { return }
        let color = InkGeometry.cgColor(stroke, dark: dark)
        switch InkGeometry.style(for: stroke.tool, width: stroke.width) {
        case .fill:
            shape.fillColor = color
            shape.strokeColor = nil
        case .stroke(let lineWidth):
            shape.fillColor = nil
            shape.strokeColor = color
            shape.lineWidth = lineWidth
        }
    }

    private func insertLayer(for stroke: InkStroke) {
        let shape = makeLayer(for: stroke)
        layersByID[stroke.id] = shape
        (stroke.tool == .highlighter ? highlights : ink).addSublayer(shape)
    }

    /// Restores the stacking order after strokes come back (undo).
    private func reorderLayers() {
        withoutActions {
            highlights.sublayers = strokes.filter { $0.tool == .highlighter }.compactMap { layersByID[$0.id] }
            ink.sublayers = strokes.filter { $0.tool != .highlighter }.compactMap { layersByID[$0.id] }
            if live.superlayer != nil, drawing { (liveTool == .highlighter ? highlights : ink).addSublayer(live) }
        }
    }

    private func fadeOut(_ ids: [UUID], stagger: Bool = false) {
        for (index, id) in ids.enumerated() {
            guard let shape = layersByID.removeValue(forKey: id) else { continue }
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = shape.presentation()?.opacity ?? 1
            fade.toValue = 0
            fade.duration = 0.22
            fade.beginTime = CACurrentMediaTime() + (stagger ? min(Double(index) * 0.012, 0.25) : 0)
            fade.fillMode = .both
            fade.timingFunction = CAMediaTimingFunction(name: .easeIn)
            fade.isRemovedOnCompletion = false
            CATransaction.begin()
            CATransaction.setCompletionBlock { shape.removeFromSuperlayer() }
            shape.add(fade, forKey: "fadeOut")
            CATransaction.commit()
        }
    }

    private func fadeIn(_ strokes: [InkStroke]) {
        for stroke in strokes {
            insertLayer(for: stroke)
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0
            fade.toValue = 1
            fade.duration = 0.2
            fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
            layersByID[stroke.id]?.add(fade, forKey: "fadeIn")
        }
    }

    // MARK: Mouse

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect, .cursorUpdate],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        trackingArea = area
    }

    override func cursorUpdate(with event: NSEvent) { cursor.set() }
    override func mouseEntered(with event: NSEvent) { cursor.set() }
    override func mouseExited(with event: NSEvent) {
        NSCursor.arrow.set()
        if !drawing { showEraser(at: nil) }
    }
    override func mouseMoved(with event: NSEvent) {
        cursor.set()
        if mode == .eraser { showEraser(at: point(event)) }
    }

    private var cursor: NSCursor {
        mode == .eraser ? .arrow : .crosshair
    }

    /// Top-left based point in the canvas.
    private func point(_ event: NSEvent) -> CGPoint {
        let p = convert(event.locationInWindow, from: nil)
        return CGPoint(x: p.x, y: bounds.height - p.y)
    }

    override func mouseDown(with event: NSEvent) {
        onFocus()
        window?.makeFirstResponder(self)
        let p = point(event)
        drawing = true
        snapped = nil
        switch mode {
        case .pen, .highlighter:
            liveTool = mode == .pen ? .pen : .highlighter
            livePoints = [InkPoint(x: p.x, y: p.y, pressure: 0.5)]
            holdAnchor = p
            beginLive()
            updateLive()
        case .shape:
            liveTool = shapeTool
            shapeStart = p
            shapeEnd = p
            beginLive()
        case .eraser:
            erased = []
            lastErasePoint = p
            erase(at: p)
            showEraser(at: p)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard drawing else { return }
        let p = point(event)
        switch mode {
        case .pen, .highlighter:
            if let snapped {
                // A straightened line keeps following the pointer, as in Notes.
                if snapped.tool == .line {
                    self.snapped?.end = p
                    updateLive()
                }
                return
            }
            addPoint(p)
            updateLive()
            if liveTool == .pen, hypot(p.x - holdAnchor.x, p.y - holdAnchor.y) > 3 {
                holdAnchor = p
                scheduleHold()
            }
        case .shape:
            shapeEnd = constrained(p, from: shapeStart, shift: event.modifierFlags.contains(.shift))
            updateLive()
        case .eraser:
            // Sample along the motion so fast sweeps don't skip thin strokes.
            let from = lastErasePoint ?? p
            let steps = max(1, Int(hypot(p.x - from.x, p.y - from.y) / 3))
            for i in 1...steps {
                let t = CGFloat(i) / CGFloat(steps)
                erase(at: CGPoint(x: from.x + (p.x - from.x) * t, y: from.y + (p.y - from.y) * t))
            }
            lastErasePoint = p
            showEraser(at: p)
        }
    }

    override func mouseUp(with event: NSEvent) {
        guard drawing else { return }
        drawing = false
        holdWork?.cancel()
        let p = point(event)
        switch mode {
        case .pen, .highlighter:
            if let snapped {
                commit(InkStroke(tool: snapped.tool, color: color, width: width.rawValue,
                                 points: [InkPoint(x: snapped.start.x, y: snapped.start.y),
                                          InkPoint(x: snapped.end.x, y: snapped.end.y)]))
            } else {
                if let last = livePoints.last, hypot(p.x - last.x, p.y - last.y) > 1 {
                    livePoints.append(InkPoint(x: p.x, y: p.y, pressure: last.pressure))
                }
                commit(InkStroke(tool: liveTool, color: color,
                                 width: liveTool == .highlighter ? InkGeometry.highlighterWidth(width) : width.rawValue,
                                 points: livePoints))
            }
        case .shape:
            if hypot(shapeEnd.x - shapeStart.x, shapeEnd.y - shapeStart.y) > 3 {
                commit(InkStroke(tool: shapeTool, color: color, width: width.rawValue,
                                 points: [InkPoint(x: shapeStart.x, y: shapeStart.y), InkPoint(x: shapeEnd.x, y: shapeEnd.y)]))
            } else {
                endLive()
            }
        case .eraser:
            if !erased.isEmpty { record(.removed(erased)) }
            erased = []
            lastErasePoint = nil
            if !bounds.contains(convert(event.locationInWindow, from: nil)) { showEraser(at: nil) }
        }
        snapped = nil
    }

    private func addPoint(_ raw: CGPoint) {
        guard let last = livePoints.last else { return }
        // Light smoothing: the ink follows slightly behind the pointer, which irons out
        // the jitter of a trackpad or a mouse.
        let target = CGPoint(x: last.x + (raw.x - last.x) * 0.62, y: last.y + (raw.y - last.y) * 0.62)
        let step = hypot(target.x - last.x, target.y - last.y)
        guard step > 0.6 else { return }
        // Simulated pressure: slow strokes get heavier, quick ones lighter.
        let speed = min(1, step / (width.rawValue * 3 + 7))
        let pressure = last.pressure + ((1 - speed) - last.pressure) * 0.3
        livePoints.append(InkPoint(x: target.x, y: target.y, pressure: pressure))
    }

    private func constrained(_ p: CGPoint, from start: CGPoint, shift: Bool) -> CGPoint {
        guard shift else { return p }
        let dx = p.x - start.x, dy = p.y - start.y
        switch shapeTool {
        case .line, .arrow:
            // 45° steps.
            let angle = (atan2(dy, dx) / (.pi / 4)).rounded() * (.pi / 4)
            let length = hypot(dx, dy)
            return CGPoint(x: start.x + cos(angle) * length, y: start.y + sin(angle) * length)
        default:
            let side = max(abs(dx), abs(dy))
            return CGPoint(x: start.x + (dx < 0 ? -side : side), y: start.y + (dy < 0 ? -side : side))
        }
    }

    // MARK: Live stroke

    private func beginLive() {
        withoutActions {
            live.removeAllAnimations()
            live.transform = CATransform3DIdentity
            live.anchorPoint = CGPoint(x: 0.5, y: 0.5)
            live.frame = bounds
            live.contentsScale = scale
            live.opacity = 1
            live.path = nil
            (liveTool == .highlighter ? highlights : ink).addSublayer(live)
        }
    }

    private func updateLive() {
        let probe = InkStroke(tool: liveTool, color: color, width: liveWidth, points: [])
        withoutActions {
            if let snapped {
                live.path = InkGeometry.shape(snapped.tool, from: snapped.start, to: snapped.end, width: width.rawValue)
                style(live, for: InkStroke(tool: snapped.tool, color: color, width: width.rawValue, points: []))
            } else if liveTool.isShape {
                live.path = InkGeometry.shape(liveTool, from: shapeStart, to: shapeEnd, width: width.rawValue)
                style(live, for: probe)
            } else {
                live.path = InkGeometry.makePath(tool: liveTool, width: liveWidth, points: livePoints)
                style(live, for: probe)
            }
        }
    }

    private var liveWidth: CGFloat {
        liveTool == .highlighter ? InkGeometry.highlighterWidth(width) : width.rawValue
    }

    private func endLive() {
        withoutActions {
            live.path = nil
            live.removeFromSuperlayer()
        }
    }

    // MARK: Draw and hold

    private func scheduleHold() {
        holdWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.straighten() }
        holdWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.55, execute: work)
    }

    private func straighten() {
        guard drawing, snapped == nil, mode == .pen, livePoints.count >= 8,
              let result = InkRecognizer.recognize(livePoints) else { return }
        snapped = result
        updateLive()
        // A small "pop" around the shape's centre, and a haptic tick.
        let center = CGRect(from: result.start, to: result.end)
        withoutActions {
            live.anchorPoint = CGPoint(x: center.midX / max(bounds.width, 1), y: center.midY / max(bounds.height, 1))
            live.position = CGPoint(x: center.midX, y: center.midY)
        }
        let pop = CASpringAnimation(keyPath: "transform.scale")
        pop.fromValue = 1.07
        pop.toValue = 1
        pop.damping = 14
        pop.stiffness = 320
        pop.duration = pop.settlingDuration
        live.add(pop, forKey: "pop")
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0.3
        fade.toValue = 1
        fade.duration = 0.18
        live.add(fade, forKey: "fade")
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }

    // MARK: Eraser

    private func erase(at p: CGPoint) {
        var removedIDs: [UUID] = []
        for index in strokes.indices.reversed() where InkGeometry.hits(strokes[index], at: p, radius: Self.eraserRadius) {
            let stroke = strokes.remove(at: index)
            erased.append((stroke, index))
            removedIDs.append(stroke.id)
        }
        guard !removedIDs.isEmpty else { return }
        fadeOut(removedIDs)
        onChange(strokes)
        publishState()
    }

    private func showEraser(at p: CGPoint?) {
        withoutActions {
            if let p { eraserRing.position = p }
        }
        let visible: Float = p == nil || mode != .eraser ? 0 : 1
        guard eraserRing.opacity != visible else { return }
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.15)
        eraserRing.opacity = visible
        CATransaction.commit()
    }

    private func modeChanged() {
        if mode != .eraser { showEraser(at: nil) }
        if let window, bounds.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil)) { cursor.set() }
    }

    // MARK: History

    private func commit(_ stroke: InkStroke) {
        withoutActions {
            endLive()
            strokes.append(stroke)
            insertLayer(for: stroke)
        }
        record(.added([stroke]))
        onChange(strokes)
    }

    private func record(_ edit: Edit) {
        undoStack.append(edit)
        if undoStack.count > 200 { undoStack.removeFirst() }
        redoStack.removeAll()
        publishState()
    }

    func undo() {
        guard let edit = undoStack.popLast() else { return }
        apply(edit, reverse: true)
        redoStack.append(edit)
        finishHistoryStep()
    }

    func redo() {
        guard let edit = redoStack.popLast() else { return }
        apply(edit, reverse: false)
        undoStack.append(edit)
        finishHistoryStep()
    }

    func clear() {
        guard !strokes.isEmpty else { return }
        let all = Array(strokes.enumerated()).map { ($0.element, $0.offset) }
        strokes.removeAll()
        // Swept away from the most recent stroke backwards.
        fadeOut(all.reversed().map(\.0.id), stagger: true)
        record(.removed(all))
        onChange(strokes)
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
    }

    private func apply(_ edit: Edit, reverse: Bool) {
        switch edit {
        case .added(let added):
            if reverse { remove(added.map(\.id)) } else { restore(added.enumerated().map { ($0.element, strokes.count + $0.offset) }) }
        case .removed(let items):
            if reverse { restore(items) } else { remove(items.map(\.0.id)) }
        }
    }

    private func remove(_ ids: [UUID]) {
        let set = Set(ids)
        strokes.removeAll { set.contains($0.id) }
        fadeOut(ids)
    }

    private func restore(_ items: [(InkStroke, Int)]) {
        for (stroke, index) in items.sorted(by: { $0.1 < $1.1 }) {
            strokes.insert(stroke, at: min(index, strokes.count))
        }
        fadeIn(items.map(\.0))
        reorderLayers()
    }

    private func finishHistoryStep() {
        onChange(strokes)
        publishState()
    }

    func publishState() {
        guard let controller else { return }
        let undo = !undoStack.isEmpty, redo = !redoStack.isEmpty, empty = strokes.isEmpty
        if controller.canUndo != undo { controller.canUndo = undo }
        if controller.canRedo != redo { controller.canRedo = redo }
        if controller.isEmpty != empty { controller.isEmpty = empty }
    }

    // MARK: Keyboard

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { onEscape() } else { super.keyDown(with: event) }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard window?.firstResponder === self else { return super.performKeyEquivalent(with: event) }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard flags.contains(.command), let key = event.charactersIgnoringModifiers?.lowercased() else {
            return super.performKeyEquivalent(with: event)
        }
        switch key {
        case "z":
            flags.contains(.shift) ? redo() : undo()
            return true
        case "c":
            if let data = InkGeometry.png(strokes) { SketchExport.copy(data) }
            return true
        default:
            return super.performKeyEquivalent(with: event)
        }
    }

    // MARK: Helpers

    private func withoutActions(_ body: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        body()
        CATransaction.commit()
    }
}

// MARK: - Export

enum SketchExport {
    static func copy(_ png: Data) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setData(png, forType: .png)
        if let image = NSImage(data: png), let tiff = image.tiffRepresentation {
            pasteboard.setData(tiff, forType: .tiff)
        }
    }

    /// Writes the sketch to a temporary PNG, for dragging it into another app.
    static func temporaryFile(_ png: Data, name: String) -> URL? {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("Islet-Croquis", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(name).appendingPathExtension("png")
        do {
            try png.write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }
}
