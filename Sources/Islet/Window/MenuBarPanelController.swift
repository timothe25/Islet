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
/// It grows out of its arrow tip on a soft spring (scale + fade), and shrinks back
/// into it when dismissed.
@MainActor
final class MenuBarPanelController: NSObject, NSWindowDelegate {
    static let width: CGFloat = 330
    private static let gap: CGFloat = 2

    private let panel: AudioPanelWindow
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
        host = NSHostingView(rootView: AnyView(content))
        super.init()

        panel.isFloatingPanel = true
        panel.level = .popUpMenu
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .transient]
        panel.delegate = self

        host.sizingOptions = []
        host.frame = NSRect(x: 0, y: 0, width: Self.width, height: 400)
        // Fixed top margin (the arrow), content follows the bubble's height.
        host.autoresizingMask = [.width, .height]
        bubble.contentHost = host

        panel.contentView = bubble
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
        panel.setFrame(frame, display: false)
        bubble.arrowX = arrowX(in: frame)
        panel.invalidateShadow()

        NSApp.activate()
        panel.alphaValue = 0
        panel.makeKeyAndOrderFront(nil)

        // Grows out of the arrow tip: a soft spring on the scale, a quick fade.
        bubble.animateScale(from: 0.86, to: 1, spring: true)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.16
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1
        }
        installMonitors()
        onVisibilityChange?(true)
    }

    func close() {
        guard panel.isVisible, !closing else { return }
        closing = true
        removeMonitors()
        onVisibilityChange?(false)
        let panel = self.panel
        bubble.animateScale(from: 1, to: 0.92, spring: false)
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.15
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.closing else { return }
                panel.orderOut(nil)
                self.bubble.resetScale()
                self.closing = false
            }
        })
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
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated { self?.panel.invalidateShadow() }
        })
    }

    private func targetFrame() -> NSRect {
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
    private func arrowX(in frame: NSRect) -> CGFloat {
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
    }

    // MARK: Scale animation (around the arrow tip)

    private func transform(scale: CGFloat) -> CATransform3D {
        // Layer-backed views scale around their origin: move the tip there and back.
        let tip = CGPoint(x: arrowX, y: bounds.height)
        var t = CATransform3DMakeTranslation(tip.x, tip.y, 0)
        t = CATransform3DScale(t, scale, scale, 1)
        return CATransform3DTranslate(t, -tip.x, -tip.y, 0)
    }

    func animateScale(from: CGFloat, to: CGFloat, spring: Bool) {
        guard let layer else { return }
        let animation: CABasicAnimation
        if spring && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let springAnimation = CASpringAnimation(keyPath: "transform")
            springAnimation.mass = 1
            springAnimation.stiffness = 260
            springAnimation.damping = 24
            springAnimation.initialVelocity = 0
            springAnimation.duration = springAnimation.settlingDuration
            animation = springAnimation
        } else {
            animation = CABasicAnimation(keyPath: "transform")
            animation.duration = 0.15
            animation.timingFunction = CAMediaTimingFunction(name: .easeIn)
        }
        animation.fromValue = transform(scale: from)
        animation.toValue = transform(scale: to)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.transform = transform(scale: to)
        CATransaction.commit()
        layer.add(animation, forKey: "bubbleScale")
    }

    func resetScale() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.removeAnimation(forKey: "bubbleScale")
        layer?.transform = CATransform3DIdentity
        CATransaction.commit()
    }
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
