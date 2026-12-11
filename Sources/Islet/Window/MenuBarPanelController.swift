import AppKit
import QuartzCore
import SwiftUI

/// The audio center's window: a speech bubble hung under Islet's menu bar icon, its
/// arrow pointing at the icon, like a popover.
///
/// A custom panel rather than an `NSPopover`: a popover's material switches between its
/// inactive and active look the moment it becomes key (on the first click inside), and
/// lets the wallpaper show through enough to hurt legibility. Here the background is a
/// material forced to its active state, with a tint of the window colour on top, so the
/// bubble looks the same before and after a click and stays readable on any wallpaper.
///
/// It grows out of its arrow tip on a soft spring (scale + fade), and folds back into it
/// when dismissed, the same way whatever closes it (its icon, a click elsewhere, Échap).
/// The shadow is drawn here rather than by the window server, which swaps a key window's
/// shadow for a smaller one the instant it loses focus (a click elsewhere): the bubble used
/// to visibly jump before fading.
@MainActor
final class MenuBarPanelController: NSObject, NSWindowDelegate {
    static let width: CGFloat = 330
    private static let gap: CGFloat = 2

    private let panel: AudioPanelWindow
    private let stage: BubbleStage
    private let bubble: BubbleView
    private let host: NSHostingView<AnyView>
    /// Height of the SwiftUI content (the bubble adds its arrow on top).
    private var height: CGFloat = 400
    private var anchor: (() -> NSRect?)?
    private var outsideMonitor: Any?
    private var keyMonitor: Any?
    private var closing = false

    var isShown: Bool { panel.isVisible && !closing }
    var onVisibilityChange: ((Bool) -> Void)?

    init<Content: View>(content: Content) {
        panel = AudioPanelWindow(contentRect: NSRect(x: 0, y: 0, width: Self.width, height: 400),
                                 styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        bubble = BubbleView(frame: NSRect(x: 0, y: 0, width: Self.width, height: 400 + Bubble.arrowHeight))
        stage = BubbleStage(bubble: bubble)
        host = NSHostingView(rootView: AnyView(content))
        super.init()

        panel.isFloatingPanel = true
        panel.level = .popUpMenu
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .transient]
        panel.delegate = self

        host.sizingOptions = []
        host.frame = NSRect(x: 0, y: 0, width: Self.width, height: 400)
        // Fixed top margin (the arrow), content follows the bubble's height.
        host.autoresizingMask = [.width, .height]
        bubble.contentHost = host

        let root = BubbleRootView(stage: stage)
        root.onClickOutsideBubble = { [weak self] in self?.close() }
        panel.contentView = root
    }

    // MARK: - Show / hide

    func show(below anchor: @escaping () -> NSRect?) {
        self.anchor = anchor
        closing = false
        // Measured before showing, so the bubble opens at its real height.
        host.frame.size.width = Self.width
        let fitting = host.fittingSize.height
        if fitting > 40 { height = ceil(fitting) }

        let frame = targetFrame()
        if !panel.isVisible || panel.frame.size != frame.size || panel.frame.origin != frame.origin {
            panel.setFrame(frame, display: false)
        }
        bubble.arrowX = arrowX(in: frame)

        NSApp.activate()
        let wasVisible = panel.isVisible
        panel.makeKeyAndOrderFront(nil)
        // Grows out of the arrow tip (or turns back mid-close, from where it was).
        stage.present(from: wasVisible ? nil : (scale: 0.86, opacity: 0))
        installMonitors()
        onVisibilityChange?(true)
    }

    func close() {
        guard panel.isVisible, !closing else { return }
        closing = true
        removeMonitors()
        onVisibilityChange?(false)
        let panel = self.panel
        stage.dismiss { [weak self] in
            guard let self, self.closing else { return }
            panel.orderOut(nil)
            self.stage.reset()
            self.closing = false
        }
    }

    /// Follows the content's height with its own curve, top edge (and arrow) pinned.
    func setContentHeight(_ value: CGFloat) {
        let next = ceil(value)
        guard next != height else { return }
        height = next
        guard panel.isVisible, !closing else { return }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = PanelMotion.duration
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.42, 0, 0.58, 1)
            context.allowsImplicitAnimation = true
            panel.animator().setFrame(targetFrame(), display: true)
        })
    }

    /// The window: the bubble plus room around it for the shadow (the arrow tip is the
    /// top edge).
    private func targetFrame() -> NSRect {
        let bubble = bubbleFrame()
        let m = BubbleStage.margin
        return NSRect(x: bubble.minX - m.width, y: bubble.minY - m.height, width: bubble.width + m.width * 2,
                      height: bubble.height + m.height)
    }

    private func bubbleFrame() -> NSRect {
        let size = NSSize(width: Self.width, height: height + Bubble.arrowHeight)
        guard let anchor = anchor?() else {
            let screen = NSScreen.main?.visibleFrame ?? .zero
            return NSRect(x: screen.maxX - size.width - 10, y: screen.maxY - size.height - Self.gap, width: size.width, height: size.height)
        }
        let screen = NSScreen.screens.first { NSMouseInRect(NSPoint(x: anchor.midX, y: anchor.midY), $0.frame, false) } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? .zero
        var x = anchor.midX - size.width / 2
        x = min(max(x, visible.minX + 8), visible.maxX - size.width - 8)
        return NSRect(x: x, y: anchor.minY - Self.gap - size.height, width: size.width, height: size.height)
    }

    /// Where the arrow sits along the top edge: under the icon, even when the bubble is
    /// pushed sideways by the edge of the screen.
    private func arrowX(in window: NSRect) -> CGFloat {
        let frame = window.insetBy(dx: BubbleStage.margin.width, dy: 0)
        guard let anchor = anchor?() else { return frame.width - 40 }
        let margin = Bubble.radius + Bubble.arrowWidth / 2 + 2
        return min(max(anchor.midX - frame.minX, margin), frame.width - margin)
    }

    // MARK: - Dismissal

    func windowDidResignKey(_ notification: Notification) {
        close()
    }

    private func installMonitors() {
        removeMonitors()
        outsideMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.keyCode == 53 else { return event }   // Échap
            MainActor.assumeIsolated { self?.close() }
            return nil
        }
    }

    private func removeMonitors() {
        if let outsideMonitor { NSEvent.removeMonitor(outsideMonitor) }
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        outsideMonitor = nil
        keyMonitor = nil
    }
}

private final class AudioPanelWindow: NSPanel {
    override var canBecomeKey: Bool { true }
}

// MARK: - Bubble

private enum Bubble {
    static let radius: CGFloat = 16
    static let arrowHeight: CGFloat = 10
    static let arrowWidth: CGFloat = 26

    /// Rounded body with an arrow on the top edge whose sides curve into the body and
    /// whose tip is rounded, like the system's popovers. Non-flipped coordinates.
    static func path(in bounds: NSRect, arrowX: CGFloat) -> NSBezierPath {
        let body = NSRect(x: bounds.minX, y: bounds.minY, width: bounds.width, height: bounds.height - arrowHeight)
        let r = min(radius, body.height / 2)
        let top = body.maxY
        let half = arrowWidth / 2
        let path = NSBezierPath()
        path.move(to: NSPoint(x: body.minX + r, y: body.minY))
        path.line(to: NSPoint(x: body.maxX - r, y: body.minY))
        path.appendArc(withCenter: NSPoint(x: body.maxX - r, y: body.minY + r), radius: r, startAngle: 270, endAngle: 0)
        path.line(to: NSPoint(x: body.maxX, y: top - r))
        path.appendArc(withCenter: NSPoint(x: body.maxX - r, y: top - r), radius: r, startAngle: 0, endAngle: 90)
        // Arrow, right side then left side.
        path.line(to: NSPoint(x: arrowX + half, y: top))
        path.curve(to: NSPoint(x: arrowX + 2.2, y: top + arrowHeight - 1.2),
                   controlPoint1: NSPoint(x: arrowX + half * 0.55, y: top),
                   controlPoint2: NSPoint(x: arrowX + 4.5, y: top + arrowHeight - 3.5))
        path.curve(to: NSPoint(x: arrowX - 2.2, y: top + arrowHeight - 1.2),
                   controlPoint1: NSPoint(x: arrowX + 1, y: top + arrowHeight),
                   controlPoint2: NSPoint(x: arrowX - 1, y: top + arrowHeight))
        path.curve(to: NSPoint(x: arrowX - half, y: top),
                   controlPoint1: NSPoint(x: arrowX - 4.5, y: top + arrowHeight - 3.5),
                   controlPoint2: NSPoint(x: arrowX - half * 0.55, y: top))
        path.line(to: NSPoint(x: body.minX + r, y: top))
        path.appendArc(withCenter: NSPoint(x: body.minX + r, y: top - r), radius: r, startAngle: 90, endAngle: 180)
        path.line(to: NSPoint(x: body.minX, y: body.minY + r))
        path.appendArc(withCenter: NSPoint(x: body.minX + r, y: body.minY + r), radius: r, startAngle: 180, endAngle: 270)
        path.close()
        return path
    }
}

/// Material always "active", clipped to the bubble shape, with a tint under the content
/// and a hairline edge over it.
private final class BubbleView: NSVisualEffectView {
    var arrowX: CGFloat = 40 {
        didSet { guard arrowX != oldValue else { return }; shapeChanged() }
    }

    var contentHost: NSView? {
        didSet {
            oldValue?.removeFromSuperview()
            guard let contentHost else { return }
            contentHost.frame = NSRect(x: 0, y: 0, width: bounds.width, height: bounds.height - Bubble.arrowHeight)
            addSubview(contentHost, positioned: .above, relativeTo: tint)
        }
    }

    private let tint = BubbleTintView()
    private let edge = BubbleEdgeView()

    override init(frame: NSRect) {
        super.init(frame: frame)
        material = .popover
        blendingMode = .behindWindow
        // Always "active": the look doesn't change when the panel becomes key.
        state = .active
        wantsLayer = true
        for view in [tint, edge] as [NSView] {
            view.frame = bounds
            view.autoresizingMask = [.width, .height]
            addSubview(view)
        }
        shapeChanged()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func setFrameSize(_ newSize: NSSize) {
        let changed = newSize != frame.size
        super.setFrameSize(newSize)
        if changed { shapeChanged() }
    }

    private func shapeChanged() {
        let bounds = self.bounds
        let arrowX = self.arrowX
        tint.shape = { Bubble.path(in: $0, arrowX: arrowX) }
        edge.shape = { Bubble.path(in: $0, arrowX: arrowX) }
        guard bounds.width > 0, bounds.height > 0 else { return }
        maskImage = NSImage(size: bounds.size, flipped: false) { rect in
            NSColor.black.setFill()
            Bubble.path(in: rect, arrowX: arrowX).fill()
            return true
        }
        onShapeChange?()
    }

    var onShapeChange: (() -> Void)?

}

/// Window-coloured veil over the material (follows light / dark mode).
private final class BubbleTintView: NSView {
    var shape: (NSRect) -> NSBezierPath = { NSBezierPath(rect: $0) } { didSet { needsDisplay = true } }

    override func draw(_ dirtyRect: NSRect) {
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        NSColor.windowBackgroundColor.withAlphaComponent(dark ? 0.62 : 0.7).setFill()
        shape(bounds).fill()
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// Hairline edge, like system popovers.
private final class BubbleEdgeView: NSView {
    var shape: (NSRect) -> NSBezierPath = { NSBezierPath(rect: $0) } { didSet { needsDisplay = true } }

    override func draw(_ dirtyRect: NSRect) {
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        (dark ? NSColor.white.withAlphaComponent(0.16) : NSColor.black.withAlphaComponent(0.1)).setStroke()
        let path = shape(bounds.insetBy(dx: 0.5, dy: 0.5))
        path.lineWidth = 1
        path.stroke()
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

// MARK: - Stage (shadow + motion)

/// Holds the bubble and its shadow, and moves them as one: scale around the arrow tip and
/// opacity, both in Core Animation (no window alpha, no window-server shadow).
private final class BubbleStage: NSView {
    /// Room around the bubble for its shadow (sides, and below).
    static let margin = CGSize(width: 34, height: 46)

    private let bubble: BubbleView
    private let shadowView = NSView()

    init(bubble: BubbleView) {
        self.bubble = bubble
        super.init(frame: bubble.frame)
        wantsLayer = true
        shadowView.wantsLayer = true
        for view in [shadowView, bubble] as [NSView] {
            view.frame = bounds
            view.autoresizingMask = [.width, .height]
            addSubview(view)
        }
        if let layer = shadowView.layer {
            layer.shadowColor = NSColor.black.cgColor
            layer.shadowOpacity = 0.32
            layer.shadowRadius = 18
            layer.shadowOffset = CGSize(width: 0, height: -10)
        }
        bubble.onShapeChange = { [weak self] in self?.updateShadowPath() }
        updateShadowPath()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        updateShadowPath()
    }

    private func updateShadowPath() {
        guard let layer = shadowView.layer, bounds.width > 0 else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.shadowPath = Bubble.path(in: bounds, arrowX: bubble.arrowX).cgPath
        CATransaction.commit()
    }

    // MARK: Motion

    private var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    private func transform(scale: CGFloat) -> CATransform3D {
        // Layer-backed views scale around their origin: move the arrow tip there and back.
        let tip = CGPoint(x: bubble.arrowX, y: bounds.height)
        var t = CATransform3DMakeTranslation(tip.x, tip.y, 0)
        t = CATransform3DScale(t, scale, scale, 1)
        return CATransform3DTranslate(t, -tip.x, -tip.y, 0)
    }

    /// Where the bubble is right now (mid-animation included).
    private var current: (scale: CGFloat, opacity: Float) {
        let presented = layer?.presentation() ?? layer
        let scale = presented.map { sqrt($0.transform.m11 * $0.transform.m11 + $0.transform.m12 * $0.transform.m12) } ?? 1
        return (scale, presented?.opacity ?? 1)
    }

    /// Opens: from `start`, or from wherever a close in progress has got to.
    func present(from start: (scale: CGFloat, opacity: Float)?) {
        guard let layer else { return }
        let from = start ?? current
        layer.removeAllAnimations()
        set(scale: 1, opacity: 1)

        let scale: CABasicAnimation
        if reduceMotion {
            scale = CABasicAnimation(keyPath: "transform")
            scale.duration = 0.01
        } else {
            let spring = CASpringAnimation(keyPath: "transform")
            spring.mass = 1
            spring.stiffness = 260
            spring.damping = 24
            spring.duration = spring.settlingDuration
            scale = spring
        }
        scale.fromValue = transform(scale: from.scale)
        scale.toValue = transform(scale: 1)
        layer.add(scale, forKey: "scale")

        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = from.opacity
        fade.toValue = 1
        fade.duration = reduceMotion ? 0.2 : 0.18 * Double(1 - from.opacity) + 0.02
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(fade, forKey: "opacity")
    }

    /// Closes: the bubble folds back into its arrow tip on a soft ease-in-out while it
    /// fades, the fade starting a beat later so the motion reads before it disappears.
    func dismiss(completion: @escaping @MainActor () -> Void) {
        guard let layer else { return completion() }
        let from = current
        layer.removeAllAnimations()
        let endScale: CGFloat = reduceMotion ? 1 : 0.84
        set(scale: endScale, opacity: 0)

        CATransaction.begin()
        CATransaction.setCompletionBlock { MainActor.assumeIsolated { completion() } }
        let duration = reduceMotion ? 0.2 : 0.3
        let scale = CABasicAnimation(keyPath: "transform")
        scale.fromValue = transform(scale: from.scale)
        scale.toValue = transform(scale: endScale)
        scale.duration = duration
        scale.timingFunction = CAMediaTimingFunction(controlPoints: 0.45, 0, 0.55, 1)
        layer.add(scale, forKey: "scale")

        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = from.opacity
        fade.toValue = 0
        fade.beginTime = CACurrentMediaTime() + (reduceMotion ? 0 : 0.05)
        fade.duration = duration - (reduceMotion ? 0 : 0.05)
        fade.fillMode = .backwards
        fade.timingFunction = CAMediaTimingFunction(controlPoints: 0.4, 0, 0.8, 0.6)
        layer.add(fade, forKey: "opacity")
        CATransaction.commit()
    }

    func reset() {
        layer?.removeAllAnimations()
        set(scale: 1, opacity: 1)
    }

    private func set(scale: CGFloat, opacity: Float) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.transform = transform(scale: scale)
        layer?.opacity = opacity
        CATransaction.commit()
    }
}

/// The window's content: the stage, inset to leave room for the shadow. A click on the
/// shadow (outside the bubble) closes it, like a click anywhere else.
private final class BubbleRootView: NSView {
    var onClickOutsideBubble: (() -> Void)?
    private let stage: BubbleStage

    init(stage: BubbleStage) {
        self.stage = stage
        super.init(frame: NSRect(x: 0, y: 0, width: stage.frame.width + BubbleStage.margin.width * 2,
                                 height: stage.frame.height + BubbleStage.margin.height))
        stage.frame = NSRect(x: BubbleStage.margin.width, y: BubbleStage.margin.height,
                             width: stage.frame.width, height: stage.frame.height)
        // Fixed width and margins: the bubble follows the window's height, top edge pinned.
        stage.autoresizingMask = [.height]
        addSubview(stage)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        guard bounds.contains(local) else { return nil }
        return stage.frame.contains(local) ? super.hitTest(point) ?? self : self
    }

    override func mouseDown(with event: NSEvent) {
        if !stage.frame.contains(convert(event.locationInWindow, from: nil)) { onClickOutsideBubble?() }
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
