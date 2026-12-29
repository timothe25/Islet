import AppKit
import SwiftUI

/// Draws the forest with Core Animation: a handful of small images moved by the window
/// server, nothing redrawn from one frame to the next. The display link exists only while
/// a game runs with the scene on screen; the rest of the time the view is a still picture.
@MainActor
final class GameSceneView: NSView {
    static let groundTop: CGFloat = 24

    private let game: GameService
    var onEscape: () -> Void = {}
    /// A click on the forest (takes the keyboard, then plays).
    var onClick: () -> Void = {}

    private var link: CADisplayLink?
    private var lastFrame: CFTimeInterval = 0

    // Back to front.
    private let world = CALayer()
    private var skies: [CALayer] = []
    private let stars = CALayer()
    private let sun = CALayer()
    private let moon = CALayer()
    private var clouds: [CALayer] = []
    private let farForest = CALayer()
    private var trees: [CALayer] = []
    private let canopy = CALayer()
    private let undergrowth = CALayer()
    private let ground = CALayer()
    private let things = CALayer()
    private let shade = CALayer()
    private let runner = CALayer()
    private let effects = CALayer()
    /// The landscape in the evening's shade, over the landscape itself (moves with it).
    private var shades: [CALayer] = []

    private var obstacleLayers: [Int: CALayer] = [:]
    private var flowerLayers: [Int: CALayer] = [:]
    private var builtWidth: CGFloat = 0
    private var moment = 0
    /// Squash and stretch of the runner: a damped spring around 1.
    private var stretch: CGFloat = 1
    private var stretchSpeed: CGFloat = 0

    init(game: GameService) {
        self.game = game
        super.init(frame: .zero)
        layer = CALayer()
        wantsLayer = true
        layer?.masksToBounds = true
        layer?.addSublayer(world)
        layerContentsRedrawPolicy = .never
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Crabe Express, jeu de course. Espace ou flèche haut pour sauter, flèche bas pour se baisser.")
        buildLayers()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    // MARK: - Building

    private func sprite(_ image: CGImage) -> CALayer {
        let layer = CALayer()
        layer.contents = image
        layer.magnificationFilter = .nearest
        layer.minificationFilter = .nearest
        layer.anchorPoint = .zero
        layer.bounds = CGRect(origin: .zero, size: GameSprites.size(image))
        return layer
    }

    private static func color(_ hex: Int) -> CGColor {
        CGColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
    }

    private func buildLayers() {
        // Morning, sunset, night: three still skies that fade into each other.
        for _ in 0..<3 {
            let sky = CALayer()
            sky.anchorPoint = .zero
            sky.magnificationFilter = .nearest
            sky.opacity = skies.isEmpty ? 1 : 0
            skies.append(sky)
            world.addSublayer(sky)
        }
        stars.opacity = 0
        world.addSublayer(stars)
        for (body, image) in [(sun, GameSprites.sun), (moon, GameSprites.moon)] {
            body.contents = image
            body.magnificationFilter = .nearest
            body.bounds = CGRect(origin: .zero, size: GameSprites.size(image))
            // Whole points, so that its pixels line up with the others.
            body.anchorPoint = .zero
            world.addSublayer(body)
        }
        moon.opacity = 0
        for _ in 0..<3 {
            let cloud = sprite(GameSprites.cloud)
            cloud.opacity = 0.85
            clouds.append(cloud)
            world.addSublayer(cloud)
        }
        for strip in [farForest, canopy, undergrowth, ground] {
            strip.anchorPoint = .zero
            strip.magnificationFilter = .nearest
        }
        world.addSublayer(farForest)
        for _ in 0..<3 {
            let tree = sprite(GameSprites.tree)
            addShade(GameSprites.shaded(GameSprites.tree), to: tree)
            trees.append(tree)
            world.addSublayer(tree)
        }
        world.addSublayer(canopy)
        world.addSublayer(undergrowth)
        world.addSublayer(ground)

        shade.backgroundColor = CGColor(gray: 0, alpha: 0.22)
        shade.bounds = CGRect(x: 0, y: 0, width: 28, height: 4)
        world.addSublayer(shade)
        world.addSublayer(things)
        runner.magnificationFilter = .nearest
        runner.minificationFilter = .nearest
        runner.anchorPoint = CGPoint(x: 0.5, y: 0)
        world.addSublayer(runner)
        world.addSublayer(effects)
    }

    /// The evening's shade falls on the landscape, not on what the player must read.
    private func addShade(_ image: CGImage, to layer: CALayer) {
        let shaded = sprite(image)
        shaded.opacity = [0, 0.4, 1][moment]
        shades.append(shaded)
        layer.addSublayer(shaded)
    }

    override func layout() {
        super.layout()
        still {
            world.frame = bounds
            guard bounds.width > 0, bounds.width != builtWidth else { return }
            builtWidth = bounds.width
            game.width = bounds.width
            let full = CGRect(origin: .zero, size: bounds.size)
            for layer in [stars, things, effects] { layer.frame = full }
            // Morning, sunset, night.
            for (sky, stops) in zip(skies, [[0x6CC8E0, 0xB5EBDD, 0xF3F8CF], [0x5A3F8E, 0xD9697F, 0xFFCB85], [0x0A1433, 0x17335C, 0x2F6A7C]]) {
                let image = GameSprites.strip(GameSprites.sky(stops, height: Int((bounds.height / GameSprites.pixel).rounded(.up))),
                                              covering: bounds.width)
                sky.contents = image
                sky.bounds = CGRect(origin: .zero, size: GameSprites.size(image))
                sky.position = .zero
            }
            for (strip, tile, y) in [(farForest, GameSprites.farForest, Self.groundTop - 2), (undergrowth, GameSprites.undergrowth, Self.groundTop - 2),
                                     (canopy, GameSprites.canopy, bounds.height - CGFloat(GameSprites.canopy.height) * GameSprites.pixel),
                                     (ground, GameSprites.groundTile, Self.groundTop - 28)] {
                let image = GameSprites.strip(tile, covering: bounds.width)
                strip.contents = image
                strip.bounds = CGRect(origin: .zero, size: GameSprites.size(image))
                strip.position = CGPoint(x: 0, y: y)
                shades.removeAll { $0.superlayer === strip }
                strip.sublayers = nil
                addShade(GameSprites.shaded(image), to: strip)
            }
            scatterStars()
            sun.position = CGPoint(x: (bounds.width * 0.74).rounded(), y: sunHeight(moment))
            moon.position = CGPoint(x: (bounds.width * 0.3).rounded(), y: moonHeight(moment))
            draw()
        }
    }

    /// Bottom of the sun and of the moon, for an hour of the day.
    private func sunHeight(_ moment: Int) -> CGFloat { [bounds.height - 72, 62, 10][moment] }
    private func moonHeight(_ moment: Int) -> CGFloat { bounds.height - (moment == 2 ? 58 : 102) }

    private func scatterStars() {
        stars.sublayers = nil
        var random = SeededRandom(state: 77)
        for _ in 0..<26 {
            let star = CALayer()
            let size: CGFloat = random.unit() < 0.2 ? 4 : 2
            star.backgroundColor = CGColor(gray: 1, alpha: 0.4 + random.unit() * 0.6)
            star.frame = CGRect(x: (random.unit() * bounds.width).rounded(), y: (60 + random.unit() * (bounds.height - 66)).rounded(),
                                width: size, height: size)
            stars.addSublayer(star)
        }
    }

    private func still(_ changes: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        changes()
        CATransaction.commit()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        needsLayout = true
    }

    // MARK: - Running

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NotificationCenter.default.removeObserver(self, name: NSWindow.didResignKeyNotification, object: nil)
        guard let window else {
            setRunning(false)
            return
        }
        // The keyboard went elsewhere (another app, the settings): nobody is playing.
        NotificationCenter.default.addObserver(self, selector: #selector(lostKeyboard), name: NSWindow.didResignKeyNotification, object: window)
        game.takeKeyboard = { [weak self] in
            guard let self else { return }
            self.window?.makeFirstResponder(self)
        }
        game.onFrame = { [weak self] events, time in self?.frame(events, time) }
        game.onRestart = { [weak self] in self?.restart() }
        game.onSkin = { [weak self] in self?.changeRunner() }
        game.takePicture = { [weak self] in self?.picture() }
        setRunning(game.phase == .running)
        layoutSubtreeIfNeeded()
        enter()
    }

    @objc private func lostKeyboard() { game.pause() }

    func setRunning(_ running: Bool) {
        guard running != (link != nil) else { return }
        if running, window != nil {
            let link = displayLink(target: self, selector: #selector(step(_:)))
            // Smooth enough at 60, even on a 120 Hz display: half the work.
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
            link.add(to: .main, forMode: .common)
            lastFrame = 0
            self.link = link
        } else {
            link?.invalidate()
            link = nil
        }
    }

    var isAnimating: Bool { link != nil }

    @objc private func step(_ link: CADisplayLink) {
        let time = lastFrame == 0 ? link.duration : link.timestamp - lastFrame
        lastFrame = link.timestamp
        game.tick(CGFloat(time))
    }

    private func frame(_ events: [GameEngine.Event], _ time: CGFloat) {
        for event in events {
            switch event {
            case .jumped:
                kick(1.22)
                puff(4, spread: 16)
            case .landed(let speed):
                kick(speed > 700 ? 0.62 : 0.76)
                puff(speed > 700 ? 8 : 5, spread: 26)
            case .flower(let id, let x, let y):
                collect(id, at: CGPoint(x: x + 7, y: y + Self.groundTop + 7))
            case .crashed, .milestone:
                break
            }
        }
        // Spring of the squash and stretch (settles in about a third of a second).
        let dt = min(time, 1 / 30)
        stretchSpeed += ((1 - stretch) * 620 - stretchSpeed * 26) * dt
        stretch += stretchSpeed * dt

        still { draw() }
        // The hour turns every 150 points: day, sunset, night, and day again.
        let next = game.engine.score / 150 % 3
        if next != moment { turn(to: next, duration: 3) }
        if events.contains(.crashed) { crashed() }
    }

    private func kick(_ value: CGFloat) {
        guard !AnimationTuning.reduceMotion else { return }
        stretch = value
        stretchSpeed = 0
    }

    // MARK: - Drawing a state

    /// Places everything where the engine says.
    private func draw() {
        let engine = game.engine
        let width = bounds.width
        guard width > 0 else { return }

        // The further, the slower.
        ground.position.x = -engine.distance.truncatingRemainder(dividingBy: 160)
        undergrowth.position.x = -(engine.distance * 0.22).truncatingRemainder(dividingBy: CGFloat(GameSprites.undergrowth.width) * GameSprites.pixel)
        farForest.position.x = -(engine.distance * 0.07).truncatingRemainder(dividingBy: CGFloat(GameSprites.farForest.width) * GameSprites.pixel)
        // The canopy belongs to the trees: same pace.
        canopy.position.x = -(engine.distance * 0.13).truncatingRemainder(dividingBy: CGFloat(GameSprites.canopy.width) * GameSprites.pixel)
        for (index, tree) in trees.enumerated() {
            let lane = width + 200
            let x = (CGFloat(index) * lane * 0.37 + 300 - engine.distance * 0.13).truncatingRemainder(dividingBy: lane)
            tree.position = CGPoint(x: (x < 0 ? x + lane : x) - 60, y: Self.groundTop + 8)
        }
        for (index, cloud) in clouds.enumerated() {
            let lane = width + 180
            let x = (CGFloat(index) * lane * 0.37 + 90 - engine.distance * (0.03 + CGFloat(index) * 0.012)).truncatingRemainder(dividingBy: lane)
            cloud.position = CGPoint(x: (x < 0 ? x + lane : x) - 60, y: bounds.height - 52 - CGFloat(index * 17 % 30))
        }

        // The runner.
        dress()
        runner.position = CGPoint(x: engine.x + 18, y: Self.groundTop - 2 + engine.y)
        let tilt = engine.isAirborne && !AnimationTuning.reduceMotion ? min(max(engine.vy / 5200, -0.1), 0.1) : 0
        runner.transform = CATransform3DScale(CATransform3DMakeRotation(tilt, 0, 0, 1), 2 - stretch, stretch, 1)
        let height = min(engine.y / 80, 1)
        shade.position = CGPoint(x: engine.x + 18, y: Self.groundTop - 2)
        shade.opacity = Float(1 - height * 0.6)
        shade.transform = CATransform3DMakeScale(1 - height * 0.45, 1, 1)

        // What is in the forest.
        sync(&obstacleLayers, with: engine.obstacles.map(\.id))
        for obstacle in engine.obstacles {
            let layer = obstacleLayers[obstacle.id] ?? add(obstacle)
            layer.position = CGPoint(x: obstacle.x, y: obstacle.y + Self.groundTop - (obstacle.kind == .macaw ? 0 : 3))
            if obstacle.kind == .macaw {
                layer.contents = Int(obstacle.x / 26) % 2 == 0 ? GameSprites.macawUp : GameSprites.macawDown
            }
        }
        sync(&flowerLayers, with: engine.flowers.map(\.id))
        for flower in engine.flowers {
            let layer = flowerLayers[flower.id] ?? addFlower(flower.id)
            let bob = flower.y > 20 && !AnimationTuning.reduceMotion ? sin(engine.distance / 45 + CGFloat(flower.id)) * 2.5 : 0
            layer.position = CGPoint(x: flower.x, y: flower.y + Self.groundTop + bob)
        }
    }

    /// The runner's picture for what it is doing.
    private func dress() {
        let engine = game.engine, look = GameSprites.look(game.skin)
        let stride = Int(engine.distance / 24) % 2
        let image: CGImage = if engine.crashed {
            look.dazed
        } else if engine.isAirborne {
            look.air
        } else if engine.isFlat {
            look.flat[stride]
        } else {
            look.run[stride]
        }
        runner.contents = image
        runner.bounds = CGRect(origin: .zero, size: GameSprites.size(image))
    }

    private func sync(_ layers: inout [Int: CALayer], with ids: [Int]) {
        guard layers.count != ids.count || !ids.allSatisfy({ layers[$0] != nil }) else { return }
        let alive = Set(ids)
        for (id, layer) in layers where !alive.contains(id) {
            layer.removeFromSuperlayer()
            layers[id] = nil
        }
    }

    private func add(_ obstacle: GameEngine.Obstacle) -> CALayer {
        let image: CGImage = switch obstacle.kind {
        case .thorn: GameSprites.thorn
        case .thorns: GameSprites.thorns
        case .pitcher: GameSprites.pitcher
        case .stump: GameSprites.stump
        case .macaw: GameSprites.macawUp
        }
        let layer = sprite(image)
        things.addSublayer(layer)
        obstacleLayers[obstacle.id] = layer
        return layer
    }

    private func addFlower(_ id: Int) -> CALayer {
        let layer = sprite(GameSprites.flower)
        things.addSublayer(layer)
        flowerLayers[id] = layer
        return layer
    }

    // MARK: - Moments (each is a finite animation, then nothing)

    /// Fades to another hour of the day; the sun and the moon trade places.
    private func turn(to next: Int, duration: CFTimeInterval) {
        moment = next
        CATransaction.begin()
        CATransaction.setAnimationDuration(duration)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeInEaseOut))
        // The next sky fades in above the others; the ones above it fade out.
        for (index, sky) in skies.enumerated() { sky.opacity = index == next || index == 0 ? 1 : 0 }
        stars.opacity = next == 2 ? 1 : 0
        moon.opacity = next == 2 ? 1 : 0
        moon.position.y = moonHeight(next)
        sun.opacity = next == 2 ? 0 : 1
        sun.position.y = sunHeight(next)
        sun.contents = next == 0 ? GameSprites.sun : GameSprites.eveningSun
        for shaded in shades { shaded.opacity = [0, 0.4, 1][next] }
        for cloud in clouds { cloud.opacity = next == 2 ? 0.25 : 0.85 }
        CATransaction.commit()
    }

    /// Blades of grass and earth thrown up by the runner's legs.
    private func puff(_ count: Int, spread: CGFloat) {
        guard !AnimationTuning.reduceMotion else { return }
        let origin = CGPoint(x: runner.position.x, y: Self.groundTop)
        for index in 0..<count {
            let side: CGFloat = index % 2 == 0 ? -1 : 1
            let reach = spread * (0.5 + .random(in: 0...0.6))
            burst(from: CGPoint(x: origin.x + side * 10, y: origin.y),
                  to: CGPoint(x: origin.x + side * reach - 18, y: origin.y - 2), rise: .random(in: 7...15),
                  color: Self.color(index % 3 == 0 ? 0xC9F28A : (index % 3 == 1 ? 0x78CB62 : 0x6E4834)), size: index % 3 == 0 ? 2 : 4, duration: .random(in: 0.28...0.44))
        }
    }

    private func burst(from start: CGPoint, to end: CGPoint, rise: CGFloat, color: CGColor, size: CGFloat, duration: CFTimeInterval) {
        let grain = CALayer()
        grain.bounds = CGRect(x: 0, y: 0, width: size, height: size)
        grain.backgroundColor = color
        grain.position = end
        grain.opacity = 0
        let path = CGMutablePath()
        path.move(to: start)
        path.addQuadCurve(to: end, control: CGPoint(x: (start.x + end.x) / 2, y: max(start.y, end.y) + rise * 2))
        let move = CAKeyframeAnimation(keyPath: "position")
        move.path = path
        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = [1, 1, 0]
        play([move, fade], on: grain, for: duration, timing: .easeOut)
    }

    /// Adds a short-lived layer that removes itself once its animations are over.
    private func play(_ animations: [CAAnimation], on layer: CALayer, for duration: CFTimeInterval, timing: CAMediaTimingFunctionName) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { layer.removeFromSuperlayer() }
        effects.addSublayer(layer)
        let group = CAAnimationGroup()
        group.animations = animations
        group.duration = duration
        group.timingFunction = CAMediaTimingFunction(name: timing)
        layer.add(group, forKey: "effect")
        CATransaction.commit()
    }

    /// A flower picked up: it leaps to the counter while square sparks burst out.
    private func collect(_ id: Int, at point: CGPoint) {
        still {
            flowerLayers.removeValue(forKey: id)?.removeFromSuperlayer()
        }
        let flower = sprite(GameSprites.flower)
        flower.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        flower.opacity = 0
        let counter = CGPoint(x: 20, y: bounds.height - 18)
        let path = CGMutablePath()
        path.move(to: point)
        path.addQuadCurve(to: counter, control: CGPoint(x: point.x + 26, y: bounds.height - 4))
        let move = CAKeyframeAnimation(keyPath: "position")
        move.path = path
        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = [1, 1, 0]
        fade.keyTimes = [0, 0.85, 1]
        let scale = CAKeyframeAnimation(keyPath: "transform.scale")
        scale.values = [1, 1.5, 0.7]
        play([move, fade, scale], on: flower, for: AnimationTuning.reduceMotion ? 0.2 : 0.5, timing: .easeInEaseOut)
        guard !AnimationTuning.reduceMotion else { return }

        for index in 0..<8 {
            let angle = CGFloat(index) / 8 * 2 * .pi
            burst(from: point, to: CGPoint(x: point.x + cos(angle) * 24, y: point.y + sin(angle) * 24), rise: 0,
                  color: Self.color(index % 2 == 0 ? 0xFFFFFF : 0xFF8FC4), size: index % 2 == 0 ? 2 : 4, duration: 0.36)
        }
    }

    /// Bumped: the forest shakes, the runner is thrown up and lands on its back.
    private func crashed() {
        still { stretch = 1; stretchSpeed = 0; draw() }
        let half = runner.bounds.height
        let rest = CATransform3DTranslate(CATransform3DMakeRotation(.pi, 0, 0, 1), 0, -half, 0)
        let floor = Self.groundTop - 2
        let from = runner.position
        still {
            runner.transform = rest
            runner.position.y = floor
            shade.opacity = 1
            shade.transform = CATransform3DIdentity
            shade.position.x = from.x
        }
        guard !AnimationTuning.reduceMotion else { return }

        let shake = CAKeyframeAnimation(keyPath: "transform.translation.x")
        shake.values = [0, -7, 6, -4, 3, -1, 0]
        shake.duration = 0.36
        world.add(shake, forKey: "shake")

        let arc = CAKeyframeAnimation(keyPath: "position.y")
        arc.values = [from.y, max(from.y, floor) + 34, floor, floor + 7, floor]
        arc.keyTimes = [0, 0.38, 0.74, 0.87, 1]
        arc.timingFunctions = [.init(name: .easeOut), .init(name: .easeIn), .init(name: .easeOut), .init(name: .easeIn)]
        let flip = CAKeyframeAnimation(keyPath: "transform")
        // Turned about its middle, as a whole.
        flip.values = (0...8).map { index -> CATransform3D in
            let angle = CGFloat.pi * CGFloat(index) / 8
            var transform = CATransform3DMakeTranslation(0, half / 2, 0)
            transform = CATransform3DRotate(transform, angle, 0, 0, 1)
            return CATransform3DTranslate(transform, 0, -half / 2, 0)
        }
        flip.keyTimes = (0...8).map { NSNumber(value: Double($0) / 8 * 0.74) }
        let tumble = CAAnimationGroup()
        tumble.animations = [arc, flip]
        tumble.duration = 0.62
        runner.add(tumble, forKey: "tumble")
        puff(8, spread: 34)
    }

    /// A new game: the last forest scrolls away, the runner hops back on its feet.
    private func restart() {
        let old = Array(obstacleLayers.values) + Array(flowerLayers.values)
        obstacleLayers.removeAll()
        flowerLayers.removeAll()
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.28)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeIn))
        CATransaction.setCompletionBlock { old.forEach { $0.removeFromSuperlayer() } }
        for layer in old {
            layer.position.y -= 34
            layer.opacity = 0
        }
        CATransaction.commit()
        runner.removeAllAnimations()
        stretch = 1
        stretchSpeed = 0
        if moment != 0 { turn(to: 0, duration: 0.6) }
        still { draw() }
        kick(0.7)
        puff(5, spread: 24)
    }

    /// Another runner was chosen: it pops up in place of the last one.
    private func changeRunner() {
        still { dress() }
        guard !AnimationTuning.reduceMotion, !game.engine.crashed else { return }
        runner.removeAnimation(forKey: "enter")
        shade.removeAnimation(forKey: "enter")
        let pop = CASpringAnimation(keyPath: "transform.scale.y")
        pop.fromValue = 0.35
        pop.toValue = 1
        pop.stiffness = 420
        pop.damping = 13
        pop.duration = 0.6
        runner.add(pop, forKey: "pop")
        puff(8, spread: 30)
    }

    /// The scene as it is on screen at this instant, mid-animation included.
    private func picture() -> NSImage? {
        guard let layer, bounds.width > 0, bounds.height > 0 else { return nil }
        let scale = window?.backingScaleFactor ?? 2
        guard let context = CGContext(data: nil, width: Int(bounds.width * scale), height: Int(bounds.height * scale), bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.scaleBy(x: scale, y: scale)
        context.interpolationQuality = .none
        (layer.presentation() ?? layer).render(in: context)
        return context.makeImage().map { NSImage(cgImage: $0, size: bounds.size) }
    }

    /// The tab opens: the runner trots in from the left, once.
    func enter() {
        guard game.phase == .ready, !AnimationTuning.reduceMotion, !SnapshotMode.isActive else { return }
        let x = GameEngine.startX + 18, ground = Self.groundTop - 2
        let path = CGMutablePath()
        path.move(to: CGPoint(x: -40, y: ground))
        let hop = (x + 40) / 3
        for index in 0..<3 {
            let start = -40 + hop * CGFloat(index)
            path.addQuadCurve(to: CGPoint(x: start + hop, y: ground), control: CGPoint(x: start + hop / 2, y: ground + 30))
        }
        let trot = CAKeyframeAnimation(keyPath: "position")
        trot.path = path
        trot.calculationMode = .paced
        trot.duration = 0.75
        trot.beginTime = CACurrentMediaTime() + 0.12
        trot.fillMode = .backwards
        trot.timingFunction = CAMediaTimingFunction(name: .easeOut)
        runner.add(trot, forKey: "enter")
        let slide = CABasicAnimation(keyPath: "position.x")
        slide.fromValue = -40
        slide.duration = 0.75
        slide.beginTime = trot.beginTime
        slide.fillMode = .backwards
        slide.timingFunction = trot.timingFunction
        shade.add(slide, forKey: "enter")
    }

    // MARK: - Keyboard and mouse

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var focusRingType: NSFocusRingType { get { .none } set {} }

    override func keyDown(with event: NSEvent) {
        guard event.modifierFlags.intersection([.command, .control, .option]).isEmpty else { return super.keyDown(with: event) }
        switch event.keyCode {
        case 49, 126, 36: if !event.isARepeat { game.press(jump: true) } // Space, up, Return
        case 125: game.press(duck: true)
        case 123: game.press(left: true)
        case 124: game.press(right: true)
        case 53: onEscape()
        default: break // Swallowed: no alert sound for a stray key.
        }
    }

    override func keyUp(with event: NSEvent) {
        switch event.keyCode {
        case 49, 126, 36: game.release(jump: true)
        case 125: game.release(duck: true)
        case 123: game.release(left: true)
        case 124: game.release(right: true)
        default: break
        }
    }

    override func mouseDown(with event: NSEvent) {
        onClick()
        game.press(jump: true)
    }

    override func mouseUp(with event: NSEvent) { game.release(jump: true) }

    #if DEBUG
    /// The scene as an image, for snapshots (they can't draw AppKit views).
    static func debugImage(_ game: GameService, size: CGSize) -> NSImage {
        let view = GameSceneView(game: game)
        view.frame = CGRect(origin: .zero, size: size)
        view.layout()
        let next = game.engine.score / 150 % 3
        if next != 0 { view.turn(to: next, duration: 0) }
        if game.engine.crashed { view.crashed(); view.effects.sublayers = nil }
        view.layer?.removeAllAnimations()
        let context = CGContext(data: nil, width: Int(size.width * 2), height: Int(size.height * 2), bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.scaleBy(x: 2, y: 2)
        context.interpolationQuality = .none
        view.layer?.render(in: context)
        return NSImage(cgImage: context.makeImage()!, size: size)
    }
    #endif
}

struct GameScene: NSViewRepresentable {
    let game: GameService
    var phase: GameService.Phase
    var onClick: () -> Void
    var onEscape: () -> Void

    func makeNSView(context: Context) -> GameSceneView {
        let view = GameSceneView(game: game)
        update(view)
        return view
    }

    func updateNSView(_ view: GameSceneView, context: Context) { update(view) }

    private func update(_ view: GameSceneView) {
        view.onClick = onClick
        view.onEscape = onEscape
        view.setRunning(phase == .running)
    }

    static func dismantleNSView(_ view: GameSceneView, coordinator: ()) { view.setRunning(false) }
}
