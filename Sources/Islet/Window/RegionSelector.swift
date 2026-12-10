import AppKit
import SwiftUI

/// Full-screen zone picker, used when the zone must be known before the capture starts
/// (recordings, delayed screenshots). Dims the screen, draws the selection with its live
/// size, and, for recordings, asks for confirmation in a small toolbar under the zone.
///
/// Keys: Échap cancels, Entrée confirms. Dragging again redraws, dragging inside the
/// zone moves it. The last zone is remembered (like ⇧⌘5).
@MainActor
enum RegionSelector {
    private static var active: Controller?

    /// Returns the zone in global Cocoa coordinates, or nil if cancelled.
    /// `confirm` nil: the zone is taken as soon as the mouse is released.
    static func pick(confirm: String?) async -> CGRect? {
        active?.finish(nil)
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? NSScreen.main else {
            return nil
        }
        return await withCheckedContinuation { continuation in
            let controller = Controller(screen: screen, confirm: confirm) { rect in
                active = nil
                continuation.resume(returning: rect)
            }
            active = controller
            controller.show()
        }
    }

    static func dismissActive() {
        active?.finish(nil)
    }

    @MainActor
    fileprivate final class Controller {
        let model: SelectionModel
        private let window: SelectorWindow
        private let screen: NSScreen
        private var completion: ((CGRect?) -> Void)?
        private var keyMonitor: Any?

        init(screen: NSScreen, confirm: String?, completion: @escaping (CGRect?) -> Void) {
            self.screen = screen
            self.completion = completion
            model = SelectionModel(confirmTitle: confirm, size: screen.frame.size)
            window = SelectorWindow(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
                                    backing: .buffered, defer: false)
            window.level = .screenSaver
            window.backgroundColor = .clear
            window.isOpaque = false
            window.hasShadow = false
            window.ignoresMouseEvents = false
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            window.isReleasedWhenClosed = false
            window.sharingType = .none
            let host = CrosshairHostingView(rootView: SelectorView(model: model))
            host.frame = NSRect(origin: .zero, size: screen.frame.size)
            window.contentView = host

            if let saved = RegionMemory.load(for: screen) { model.rect = saved; model.phase = .ready }
            model.onDone = { [weak self] rect in self?.finish(rect) }
        }

        func show() {
            NSApp.activate()
            window.alphaValue = 0
            window.makeKeyAndOrderFront(nil)
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.18
                window.animator().alphaValue = 1
            }
            keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self else { return event }
                switch event.keyCode {
                case 53: self.finish(nil); return nil                       // Échap
                case 36, 76: self.model.confirm(); return nil               // Entrée
                default: return event
                }
            }
        }

        func finish(_ rect: CGRect?) {
            guard let completion else { return }
            self.completion = nil
            if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
            keyMonitor = nil
            // View coordinates (top-left origin) → global Cocoa coordinates.
            let global = rect.map { r in
                CGRect(x: screen.frame.minX + r.minX, y: screen.frame.maxY - r.maxY, width: r.width, height: r.height)
            }
            if let rect { RegionMemory.save(rect, for: screen) }
            let window = self.window
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = rect == nil ? 0.16 : 0.12
                window.animator().alphaValue = 0
            }, completionHandler: {
                window.orderOut(nil)
            })
            completion(global)
        }
    }
}

private final class SelectorWindow: NSPanel {
    override var canBecomeKey: Bool { true }
}

private final class CrosshairHostingView<Content: View>: NSHostingView<Content> {
    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .crosshair)
    }
}

/// Remembers the last zone per screen, for this session only.
@MainActor
private enum RegionMemory {
    private static var zones: [String: CGRect] = [:]
    private static func key(_ screen: NSScreen) -> String { "\(screen.frame)" }
    static func save(_ rect: CGRect, for screen: NSScreen) { zones[key(screen)] = rect }
    static func load(for screen: NSScreen) -> CGRect? { zones[key(screen)] }
}

@MainActor
private final class SelectionModel: ObservableObject {
    enum Phase { case empty, drawing, ready }

    let confirmTitle: String?
    let size: CGSize
    @Published var rect: CGRect = .zero
    @Published var phase: Phase = .empty
    var onDone: ((CGRect) -> Void)?

    init(confirmTitle: String?, size: CGSize) {
        self.confirmTitle = confirmTitle
        self.size = size
    }

    func confirm() {
        guard phase == .ready, rect.width >= 8, rect.height >= 8 else { return }
        onDone?(rect.integral)
    }
}

private struct SelectorView: View {
    @ObservedObject var model: SelectionModel

    @State private var dragOrigin: CGPoint?
    @State private var moveOffset: CGSize?
    @State private var appeared = false

    var body: some View {
        let rect = model.rect
        let hasRect = model.phase != .empty && rect.width > 0 && rect.height > 0
        ZStack(alignment: .topLeading) {
            // Dimmed screen with the zone cut out.
            Path { path in
                path.addRect(CGRect(origin: .zero, size: model.size))
                if hasRect { path.addRoundedRect(in: rect, cornerSize: CGSize(width: 2, height: 2)) }
            }
            .fill(Color.black.opacity(0.38), style: FillStyle(eoFill: true))

            if hasRect {
                RoundedRectangle(cornerRadius: 2)
                    .strokeBorder(.white, lineWidth: 1.5)
                    .shadow(color: .black.opacity(0.35), radius: 3)
                    .frame(width: rect.width, height: rect.height)
                    .offset(x: rect.minX, y: rect.minY)
                    .allowsHitTesting(false)
                handles(rect)
                sizeBadge(rect)
                if model.phase == .ready, let title = model.confirmTitle {
                    toolbar(title: title, rect: rect)
                        .transition(.scale(scale: 0.85, anchor: .top).combined(with: .opacity))
                }
            } else {
                hint
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .transition(.opacity)
            }
        }
        .frame(width: model.size.width, height: model.size.height, alignment: .topLeading)
        .contentShape(Rectangle())
        .gesture(drag)
        .opacity(appeared ? 1 : 0)
        .onAppear { withAnimation(.easeOut(duration: 0.2)) { appeared = true } }
        .animation(.spring(response: 0.3, dampingFraction: 0.82), value: model.phase)
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { value in
                if dragOrigin == nil && moveOffset == nil {
                    // Start inside the current zone: move it; elsewhere: draw a new one.
                    if model.phase == .ready && model.rect.contains(value.startLocation) {
                        moveOffset = CGSize(width: value.startLocation.x - model.rect.minX,
                                            height: value.startLocation.y - model.rect.minY)
                    } else {
                        dragOrigin = value.startLocation
                    }
                }
                if let moveOffset {
                    var origin = CGPoint(x: value.location.x - moveOffset.width, y: value.location.y - moveOffset.height)
                    origin.x = min(max(origin.x, 0), model.size.width - model.rect.width)
                    origin.y = min(max(origin.y, 0), model.size.height - model.rect.height)
                    model.rect.origin = origin
                } else if let origin = dragOrigin {
                    let x = min(max(value.location.x, 0), model.size.width)
                    let y = min(max(value.location.y, 0), model.size.height)
                    model.rect = CGRect(x: min(origin.x, x), y: min(origin.y, y),
                                        width: abs(x - origin.x), height: abs(y - origin.y))
                    if model.phase != .drawing { model.phase = .drawing }
                }
            }
            .onEnded { _ in
                let moved = moveOffset != nil
                dragOrigin = nil
                moveOffset = nil
                guard model.rect.width >= 8, model.rect.height >= 8 else {
                    model.phase = .empty
                    return
                }
                model.phase = .ready
                // Screenshots: released = taken. Recordings wait for "Enregistrer".
                if model.confirmTitle == nil && !moved { model.confirm() }
            }
    }

    private var hint: some View {
        VStack(spacing: 8) {
            Image(systemName: model.confirmTitle == nil ? "camera.viewfinder" : "record.circle")
                .font(.system(size: 26, weight: .medium))
                .symbolEffect(.pulse, options: .repeating)
            Text("Faites glisser pour choisir une zone")
                .font(.system(size: 15, weight: .semibold))
            Text("Échap pour annuler")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(0.6))
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 26)
        .padding(.vertical, 18)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(.black.opacity(0.55)))
        .allowsHitTesting(false)
    }

    private func handles(_ rect: CGRect) -> some View {
        let points = [CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY),
                      CGPoint(x: rect.minX, y: rect.maxY), CGPoint(x: rect.maxX, y: rect.maxY)]
        return ForEach(0..<4, id: \.self) { index in
            Circle()
                .fill(.white)
                .frame(width: 9, height: 9)
                .shadow(color: .black.opacity(0.4), radius: 2)
                .position(points[index])
                .allowsHitTesting(false)
        }
    }

    private func sizeBadge(_ rect: CGRect) -> some View {
        let scale = NSScreen.main?.backingScaleFactor ?? 2
        let text = "\(Int(rect.width * scale)) × \(Int(rect.height * scale))"
        // Inside the top-left corner when there's no room above.
        let y = rect.minY > 30 ? rect.minY - 16 : rect.minY + 16
        return Text(text)
            .font(.system(size: 11, weight: .semibold).monospacedDigit())
            .foregroundStyle(.white)
            .padding(.horizontal, 8)
            .frame(height: 22)
            .background(Capsule().fill(.black.opacity(0.7)))
            .fixedSize()
            .position(x: rect.minX + 44, y: y)
            .allowsHitTesting(false)
    }

    private func toolbar(title: String, rect: CGRect) -> some View {
        // Under the zone, or inside its bottom edge when it touches the bottom of the screen.
        let below = rect.maxY + 46 < model.size.height
        let y = below ? rect.maxY + 28 : rect.maxY - 30
        return HStack(spacing: 6) {
            Button {
                model.onDone?(model.rect.integral)
            } label: {
                HStack(spacing: 6) {
                    Circle().fill(.red).frame(width: 9, height: 9)
                    Text(title).font(.system(size: 12.5, weight: .semibold))
                }
                .padding(.horizontal, 14)
                .frame(height: 32)
                .background(Capsule().fill(.white.opacity(0.16)))
                .contentShape(Capsule())
            }
            .buttonStyle(PressScaleButtonStyle(scale: 0.94))
            .keyboardShortcut(.defaultAction)
            Text("Entrée")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.5))
                .padding(.trailing, 8)
        }
        .foregroundStyle(.white)
        .padding(4)
        .background(Capsule().fill(.black.opacity(0.72)))
        .overlay(Capsule().strokeBorder(.white.opacity(0.12), lineWidth: 0.5))
        .fixedSize()
        .position(x: min(max(rect.midX, 90), model.size.width - 90), y: y)
    }
}

// MARK: - Outline while recording a zone

/// A thin frame drawn just outside the recorded zone (so it never appears in the movie),
/// click-through, shown for as long as the recording runs.
@MainActor
final class RegionOutline {
    private let window: NSWindow

    init(around rect: CGRect) {
        let inset: CGFloat = -4
        let frame = rect.insetBy(dx: inset, dy: inset)
        window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.level = .statusBar
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.isReleasedWhenClosed = false
        window.sharingType = .none
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        window.contentView = NSHostingView(rootView: OutlineView())
        window.alphaValue = 0
        window.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.25
            window.animator().alphaValue = 1
        }
    }

    func close() {
        let window = self.window
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.2
            window.animator().alphaValue = 0
        }, completionHandler: {
            window.orderOut(nil)
        })
    }
}

private struct OutlineView: View {
    @State private var phase: CGFloat = 0

    var body: some View {
        RoundedRectangle(cornerRadius: 4)
            .strokeBorder(Color.red.opacity(0.85), style: StrokeStyle(lineWidth: 2, dash: [8, 6], dashPhase: phase))
            .onAppear {
                withAnimation(.linear(duration: 1.4).repeatForever(autoreverses: false)) { phase = -28 }
            }
    }
}
