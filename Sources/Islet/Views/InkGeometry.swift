import AppKit

/// Turns strokes into paths. Shared by the live canvas (Core Animation layers), the
/// sidebar thumbnails and image export, so a sketch looks the same everywhere.
enum InkGeometry {
    enum Style: Equatable {
        /// Pen ink is a filled outline (its width varies along the stroke).
        case fill
        case stroke(lineWidth: CGFloat)
    }

    static func style(for tool: InkTool, width: CGFloat) -> Style {
        tool == .pen ? .fill : .stroke(lineWidth: width)
    }

    /// Opacity of a stroke's colour (the highlighter is translucent; a little denser on a
    /// dark page, where a light wash would look muddy).
    static func alpha(for tool: InkTool, dark: Bool) -> CGFloat {
        tool == .highlighter ? (dark ? 0.6 : 0.38) : 1
    }

    static func cgColor(_ stroke: InkStroke, dark: Bool) -> CGColor {
        stroke.color.nsColor(dark: dark).withAlphaComponent(alpha(for: stroke.tool, dark: dark)).cgColor
    }

    /// Highlighter width for a pen width preset.
    static func highlighterWidth(_ width: InkWidth) -> CGFloat { width.rawValue * 3.2 + 6 }

    // MARK: Paths

    nonisolated(unsafe) private static let cache: NSCache<NSUUID, CGPath> = {
        let cache = NSCache<NSUUID, CGPath>()
        cache.countLimit = 4000
        return cache
    }()

    /// Path of a committed stroke (cached: strokes never change once drawn).
    static func path(for stroke: InkStroke) -> CGPath {
        let key = stroke.id as NSUUID
        if let cached = cache.object(forKey: key) { return cached }
        let path = makePath(tool: stroke.tool, width: stroke.width, points: stroke.points)
        cache.setObject(path, forKey: key)
        return path
    }

    static func makePath(tool: InkTool, width: CGFloat, points: [InkPoint]) -> CGPath {
        switch tool {
        case .pen:
            return penOutline(points, width: width)
        case .highlighter:
            return centerline(points.map(\.cgPoint))
        case .line, .arrow, .rectangle, .ellipse:
            guard let a = points.first?.cgPoint, let b = points.last?.cgPoint else { return CGMutablePath() }
            return shape(tool, from: a, to: b, width: width)
        }
    }

    static func shape(_ tool: InkTool, from a: CGPoint, to b: CGPoint, width: CGFloat) -> CGPath {
        let path = CGMutablePath()
        switch tool {
        case .line:
            path.move(to: a)
            path.addLine(to: b)
        case .arrow:
            path.move(to: a)
            path.addLine(to: b)
            let length = hypot(b.x - a.x, b.y - a.y)
            guard length > 1 else { break }
            let head = min(max(10, width * 3.4), length * 0.45)
            let angle = atan2(b.y - a.y, b.x - a.x)
            let spread = CGFloat.pi * 0.83
            path.move(to: CGPoint(x: b.x + cos(angle + spread) * head, y: b.y + sin(angle + spread) * head))
            path.addLine(to: b)
            path.addLine(to: CGPoint(x: b.x + cos(angle - spread) * head, y: b.y + sin(angle - spread) * head))
        case .rectangle:
            let rect = CGRect(from: a, to: b)
            let radius = min(5, rect.width / 2, rect.height / 2)
            path.addRoundedRect(in: rect, cornerWidth: radius, cornerHeight: radius)
        case .ellipse:
            path.addEllipse(in: CGRect(from: a, to: b))
        case .pen, .highlighter:
            break
        }
        return path
    }

    /// A smooth line through the points (midpoint quadratic smoothing).
    static func centerline(_ points: [CGPoint]) -> CGPath {
        let path = CGMutablePath()
        guard let first = points.first else { return path }
        path.move(to: first)
        if points.count == 1 {
            path.addLine(to: CGPoint(x: first.x + 0.01, y: first.y))
            return path
        }
        for i in 1..<points.count - 1 {
            path.addQuadCurve(to: points[i].mid(points[i + 1]), control: points[i])
        }
        path.addLine(to: points[points.count - 1])
        return path
    }

    /// Variable-width ink: the outline of the stroke, thicker where it was drawn slowly,
    /// with softly tapered ends and round caps.
    static func penOutline(_ points: [InkPoint], width: CGFloat) -> CGPath {
        let path = CGMutablePath()
        guard let first = points.first else { return path }
        let base = width / 2

        var lengths: [CGFloat] = [0]
        lengths.reserveCapacity(points.count)
        for i in 1..<max(points.count, 1) {
            lengths.append(lengths[i - 1] + hypot(points[i].x - points[i - 1].x, points[i].y - points[i - 1].y))
        }
        let total = lengths.last ?? 0
        guard points.count > 1, total > 0.5 else {
            let r = base * pressureFactor(first.pressure)
            path.addEllipse(in: CGRect(x: first.x - r, y: first.y - r, width: r * 2, height: r * 2))
            return path
        }

        let taperStart = min(total * 0.3, width * 3 + 6)
        let taperEnd = min(total * 0.3, width * 4 + 8)
        let count = points.count
        var left: [CGPoint] = [], right: [CGPoint] = [], radii: [CGFloat] = [], tangents: [CGPoint] = []
        left.reserveCapacity(count); right.reserveCapacity(count)
        var lastTangent = CGPoint(x: 1, y: 0)
        for i in 0..<count {
            let prev = points[max(i - 1, 0)].cgPoint, next = points[min(i + 1, count - 1)].cgPoint
            var t = CGPoint(x: next.x - prev.x, y: next.y - prev.y)
            let len = hypot(t.x, t.y)
            if len > 0.0001 { t = CGPoint(x: t.x / len, y: t.y / len) } else { t = lastTangent }
            lastTangent = t
            let start = taper(lengths[i] / max(taperStart, 0.001))
            let end = taper((total - lengths[i]) / max(taperEnd, 0.001))
            let r = max(0.35, base * pressureFactor(points[i].pressure) * min(start, end))
            let n = CGPoint(x: -t.y, y: t.x)
            let p = points[i].cgPoint
            left.append(CGPoint(x: p.x + n.x * r, y: p.y + n.y * r))
            right.append(CGPoint(x: p.x - n.x * r, y: p.y - n.y * r))
            radii.append(r)
            tangents.append(t)
        }

        let k: CGFloat = 0.5523
        func cap(_ center: CGPoint, _ t: CGPoint, _ r: CGFloat, from a: CGPoint, to b: CGPoint) {
            // Half circle from `a` to `b` around `center`, bulging along `t`.
            let n = CGPoint(x: (a.x - center.x) / max(r, 0.0001), y: (a.y - center.y) / max(r, 0.0001))
            let tip = CGPoint(x: center.x + t.x * r, y: center.y + t.y * r)
            path.addCurve(to: tip,
                          control1: CGPoint(x: a.x + t.x * r * k, y: a.y + t.y * r * k),
                          control2: CGPoint(x: tip.x + n.x * r * k, y: tip.y + n.y * r * k))
            path.addCurve(to: b,
                          control1: CGPoint(x: tip.x - n.x * r * k, y: tip.y - n.y * r * k),
                          control2: CGPoint(x: b.x + t.x * r * k, y: b.y + t.y * r * k))
        }

        path.move(to: left[0])
        for i in 1..<count - 1 { path.addQuadCurve(to: left[i].mid(left[i + 1]), control: left[i]) }
        path.addLine(to: left[count - 1])
        cap(points[count - 1].cgPoint, tangents[count - 1], radii[count - 1], from: left[count - 1], to: right[count - 1])
        for i in stride(from: count - 2, to: 0, by: -1) { path.addQuadCurve(to: right[i].mid(right[i - 1]), control: right[i]) }
        path.addLine(to: right[0])
        let t0 = CGPoint(x: -tangents[0].x, y: -tangents[0].y)
        cap(points[0].cgPoint, t0, radii[0], from: right[0], to: left[0])
        path.closeSubpath()
        return path
    }

    private static func pressureFactor(_ p: CGFloat) -> CGFloat { 0.5 + 0.75 * min(max(p, 0), 1) }

    /// 0…1 → 0.45…1, eased.
    private static func taper(_ x: CGFloat) -> CGFloat {
        let t = min(max(x, 0), 1)
        return 0.45 + 0.55 * sin(t * .pi / 2)
    }

    // MARK: Hit testing

    static func bounds(of stroke: InkStroke) -> CGRect {
        path(for: stroke).boundingBoxOfPath.insetBy(dx: -stroke.width / 2 - 2, dy: -stroke.width / 2 - 2)
    }

    /// Whether the eraser (a disc) touches the stroke.
    static func hits(_ stroke: InkStroke, at p: CGPoint, radius: CGFloat) -> Bool {
        guard bounds(of: stroke).insetBy(dx: -radius, dy: -radius).contains(p) else { return false }
        let reach = radius + stroke.width / 2
        switch stroke.tool {
        case .pen, .highlighter:
            let pts = stroke.points
            if pts.count == 1 { return hypot(pts[0].x - p.x, pts[0].y - p.y) <= reach + 1 }
            for i in 1..<pts.count where distance(p, pts[i - 1].cgPoint, pts[i].cgPoint) <= reach {
                return true
            }
            return false
        case .line, .arrow:
            guard let a = stroke.points.first?.cgPoint, let b = stroke.points.last?.cgPoint else { return false }
            return distance(p, a, b) <= reach
        case .rectangle:
            guard let a = stroke.points.first?.cgPoint, let b = stroke.points.last?.cgPoint else { return false }
            let r = CGRect(from: a, to: b)
            let corners = [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY),
                           CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY)]
            return (0..<4).contains { distance(p, corners[$0], corners[($0 + 1) % 4]) <= reach }
        case .ellipse:
            guard let a = stroke.points.first?.cgPoint, let b = stroke.points.last?.cgPoint else { return false }
            let r = CGRect(from: a, to: b)
            let rx = max(r.width / 2, 0.5), ry = max(r.height / 2, 0.5)
            let d = hypot((p.x - r.midX) / rx, (p.y - r.midY) / ry)
            return abs(d - 1) * min(rx, ry) <= reach
        }
    }

    /// Distance from `p` to the segment `a`–`b`.
    static func distance(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y
        let lengthSquared = dx * dx + dy * dy
        guard lengthSquared > 0.0001 else { return hypot(p.x - a.x, p.y - a.y) }
        let t = min(max(((p.x - a.x) * dx + (p.y - a.y) * dy) / lengthSquared, 0), 1)
        return hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy))
    }

    // MARK: Export

    /// The sketch as a PNG on a white background (ink in dark colours), cropped to the
    /// drawing with a margin. Ready to paste in any app.
    static func png(_ strokes: [InkStroke], scale: CGFloat = 3) -> Data? {
        guard !strokes.isEmpty else { return nil }
        let content = strokes.map(bounds(of:)).reduce(CGRect.null) { $0.union($1) }
        let frame = content.insetBy(dx: -18, dy: -18).integral
        let pixelsWide = Int(frame.width * scale), pixelsHigh = Int(frame.height * scale)
        guard pixelsWide > 0, pixelsHigh > 0, pixelsWide * pixelsHigh < 60_000_000,
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: pixelsWide, height: pixelsHigh, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.setFillColor(NSColor.white.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: pixelsWide, height: pixelsHigh))
        // Canvas coordinates are top-left based.
        context.translateBy(x: 0, y: CGFloat(pixelsHigh))
        context.scaleBy(x: scale, y: -scale)
        context.translateBy(x: -frame.minX, y: -frame.minY)
        draw(strokes, in: context, dark: false)
        guard let image = context.makeImage() else { return nil }
        let rep = NSBitmapImageRep(cgImage: image)
        rep.size = frame.size
        return rep.representation(using: .png, properties: [:])
    }

    /// Draws strokes highlighter-first, as the canvas stacks them.
    static func draw(_ strokes: [InkStroke], in context: CGContext, dark: Bool) {
        for pass in [true, false] {
            for stroke in strokes where (stroke.tool == .highlighter) == pass {
                context.addPath(path(for: stroke))
                context.setLineCap(.round)
                context.setLineJoin(.round)
                switch style(for: stroke.tool, width: stroke.width) {
                case .fill:
                    context.setFillColor(cgColor(stroke, dark: dark))
                    context.fillPath()
                case .stroke(let lineWidth):
                    context.setStrokeColor(cgColor(stroke, dark: dark))
                    context.setLineWidth(lineWidth)
                    context.strokePath()
                }
            }
        }
    }
}

// MARK: - Shape recognition

/// "Draw and hold": a hand-drawn line, rectangle or ellipse straightens itself.
enum InkRecognizer {
    struct Result: Equatable {
        var tool: InkTool
        var start: CGPoint
        var end: CGPoint
    }

    static func recognize(_ points: [InkPoint]) -> Result? {
        let pts = points.map(\.cgPoint)
        guard pts.count >= 6, let first = pts.first, let last = pts.last else { return nil }
        let box = pts.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }
        let size = max(box.width, box.height)
        guard size > 14 else { return nil }

        // Straight line: every point stays close to the chord.
        let chord = hypot(last.x - first.x, last.y - first.y)
        if chord > 18 {
            let deviation = pts.map { InkGeometry.distance($0, first, last) }.max() ?? 0
            if deviation < max(3.5, chord * 0.07) {
                return Result(tool: .line, start: first, end: last)
            }
        }

        // Closed shapes: the end comes back near the start.
        guard hypot(last.x - first.x, last.y - first.y) < size * 0.3, box.width > 12, box.height > 12 else { return nil }
        let rx = box.width / 2, ry = box.height / 2
        let center = CGPoint(x: box.midX, y: box.midY)
        let ellipseError = pts.map { abs(hypot(($0.x - center.x) / rx, ($0.y - center.y) / ry) - 1) }.mean
        let rectangleError = pts.map {
            min(abs($0.x - box.minX), abs($0.x - box.maxX), abs($0.y - box.minY), abs($0.y - box.maxY))
                / min(box.width, box.height)
        }.mean
        if rectangleError < ellipseError * 0.75, rectangleError < 0.07 {
            return Result(tool: .rectangle, start: CGPoint(x: box.minX, y: box.minY), end: CGPoint(x: box.maxX, y: box.maxY))
        }
        if ellipseError < 0.13 {
            return Result(tool: .ellipse, start: CGPoint(x: box.minX, y: box.minY), end: CGPoint(x: box.maxX, y: box.maxY))
        }
        return nil
    }
}

// MARK: - Helpers

extension CGPoint {
    func mid(_ other: CGPoint) -> CGPoint { CGPoint(x: (x + other.x) / 2, y: (y + other.y) / 2) }
}

extension CGRect {
    init(from a: CGPoint, to b: CGPoint) {
        self.init(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
    }
}

private extension Array where Element == CGFloat {
    var mean: CGFloat { isEmpty ? 0 : reduce(0, +) / CGFloat(count) }
}
