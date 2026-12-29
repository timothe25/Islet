import CoreGraphics
import Foundation

/// Rules of "Crabe Express": a crab dashes through the rainforest, hops over thorns,
/// pitcher plants and stumps, flattens itself under the macaws and picks up flowers.
///
/// Pure logic (points, seconds, y upwards from the ground): no timer and no drawing, so it
/// can be played by the self-test.
struct GameEngine {
    enum Kind: CaseIterable {
        case thorn, thorns, pitcher, stump, macaw

        var size: CGSize {
            switch self {
            case .thorn: CGSize(width: 20, height: 16)
            case .thorns: CGSize(width: 38, height: 16)
            case .pitcher: CGSize(width: 16, height: 30)
            case .stump: CGSize(width: 34, height: 26)
            case .macaw: CGSize(width: 32, height: 20)
            }
        }
    }

    struct Obstacle: Identifiable {
        let id: Int
        var kind: Kind
        var x: CGFloat
        var y: CGFloat
        /// Speed of its own, on top of the forest's (macaws fly toward the runner).
        var ownSpeed: CGFloat = 0

        /// A little smaller than the drawing: a near miss is a miss.
        var hitBox: CGRect {
            CGRect(x: x, y: y, width: kind.size.width, height: kind.size.height)
                .insetBy(dx: 4, dy: kind == .macaw ? 4 : 2)
        }
    }

    struct Flower: Identifiable {
        let id: Int
        var x: CGFloat
        var y: CGFloat
    }

    enum Event: Equatable {
        case jumped, landed(speed: CGFloat), crashed
        case flower(id: Int, x: CGFloat, y: CGFloat)
        /// Every `milestone` points.
        case milestone(Int)
    }

    /// What the player holds down.
    struct Input: Equatable {
        var jump = false
        var duck = false
        var left = false
        var right = false
    }

    static let standing = CGSize(width: 36, height: 24)
    static let flat = CGSize(width: 36, height: 14)
    static let startX: CGFloat = 64
    static let startSpeed: CGFloat = 245
    static let topSpeed: CGFloat = 520
    static let milestone = 100
    static let flowerPoints = 10

    private static let gravity: CGFloat = 1900
    private static let jumpSpeed: CGFloat = 525
    private static let pointLength: CGFloat = 26

    var width: CGFloat = 620
    var input = Input()

    private(set) var x = startX
    private(set) var y: CGFloat = 0
    private(set) var vy: CGFloat = 0
    private(set) var speed = startSpeed
    /// How far the forest has scrolled.
    private(set) var distance: CGFloat = 0
    private(set) var obstacles: [Obstacle] = []
    private(set) var flowers: [Flower] = []
    private(set) var flowerCount = 0
    private(set) var crashed = false

    private var elapsed: CGFloat = 0
    private var nextObstacle: CGFloat = 520
    private var nextFlower: CGFloat = 900
    /// A jump pressed just before landing still counts.
    private var jumpBuffer: CGFloat = 0
    private var ids = 0
    private var lastKind: Kind?
    private var random: SeededRandom

    init(seed: UInt64 = .random(in: 1...UInt64.max)) {
        random = SeededRandom(state: seed)
    }

    var score: Int { Int(distance / Self.pointLength) + flowerCount * Self.flowerPoints }
    var isAirborne: Bool { y > 0 || vy > 0 }
    var isFlat: Bool { input.duck && !isAirborne }

    var runnerBox: CGRect {
        let size = isFlat ? Self.flat : Self.standing
        return CGRect(x: x, y: y, width: size.width, height: size.height).insetBy(dx: 6, dy: 2)
    }

    mutating func pressJump() {
        input.jump = true
        jumpBuffer = 0.11
    }

    /// Letting go early makes a smaller hop.
    mutating func releaseJump() {
        input.jump = false
        if vy > 230 { vy = 230 }
    }

    /// Advances the game. Long frames are cut into small steps, so nothing is ever jumped
    /// over between two frames.
    mutating func advance(by time: CGFloat) -> [Event] {
        var events: [Event] = []
        var left = min(time, 0.1)
        while left > 0, !crashed {
            step(min(left, 1 / 120), &events)
            left -= 1 / 120
        }
        return events
    }

    private mutating func step(_ dt: CGFloat, _ events: inout [Event]) {
        let scoreBefore = score
        elapsed += dt
        speed = min(Self.startSpeed + elapsed * 4.2, Self.topSpeed)
        distance += speed * dt

        // Left and right: a few steps back to see things coming, or forward for a flower.
        let drift: CGFloat = (input.right ? 1 : 0) - (input.left ? 1 : 0)
        x = min(max(x + drift * 190 * dt, 16), width * 0.42)

        // Vertical.
        jumpBuffer = max(jumpBuffer - dt, 0)
        if jumpBuffer > 0, !isAirborne {
            jumpBuffer = 0
            vy = input.jump ? Self.jumpSpeed : 330
            events.append(.jumped)
        }
        if isAirborne {
            // Down in the air: dives back to the ground.
            vy -= Self.gravity * (input.duck ? 2.8 : 1) * dt
            y += vy * dt
            if y <= 0 {
                events.append(.landed(speed: -vy))
                y = 0
                vy = 0
            }
        }

        // The forest.
        for index in obstacles.indices { obstacles[index].x -= (speed + obstacles[index].ownSpeed) * dt }
        for index in flowers.indices { flowers[index].x -= speed * dt }
        obstacles.removeAll { $0.x < -60 }
        flowers.removeAll { $0.x < -30 }
        if distance >= nextObstacle { addObstacle() }
        if distance >= nextFlower { addFlower() }

        let runner = runnerBox
        for flower in flowers where runner.insetBy(dx: -8, dy: -6).intersects(CGRect(x: flower.x, y: flower.y, width: 14, height: 14)) {
            flowerCount += 1
            events.append(.flower(id: flower.id, x: flower.x, y: flower.y))
        }
        flowers.removeAll { flower in events.contains { if case .flower(flower.id, _, _) = $0 { true } else { false } } }

        if score / Self.milestone > scoreBefore / Self.milestone {
            events.append(.milestone(score / Self.milestone * Self.milestone))
        }
        if obstacles.contains(where: { $0.hitBox.intersects(runner) }) {
            crashed = true
            events.append(.crashed)
        }
    }

    private mutating func addObstacle() {
        // Harder kinds come in as the runner warms up.
        var kinds: [Kind] = [.thorn, .thorn, .stump]
        if elapsed > 8 { kinds += [.pitcher, .thorns] }
        if elapsed > 16 { kinds += [.macaw, .macaw] }
        var kind = kinds[random.index(kinds.count)]
        if kind == lastKind { kind = kinds[random.index(kinds.count)] }
        lastKind = kind

        ids += 1
        var obstacle = Obstacle(id: ids, kind: kind, x: width + 30, y: 0)
        if kind == .macaw {
            // Skims the ground (hop), at eye level (flatten) or high (leave it alone).
            obstacle.y = [4, 19, 19, 52][random.index(4)]
            obstacle.ownSpeed = 24
        }
        obstacles.append(obstacle)
        // Always room to land and take off again, whatever the speed.
        let room = speed * 0.78 + 70
        nextObstacle = distance + room + random.unit() * speed * 0.75
    }

    private mutating func addFlower() {
        ids += 1
        let high = random.unit() < 0.55
        let flower = Flower(id: ids, x: width + 40, y: high ? 50 + random.unit() * 14 : 6)
        // Never inside something that hurts.
        let clear = !obstacles.contains { abs($0.x - flower.x) < 60 && abs($0.y - flower.y) < 34 }
        if clear { flowers.append(flower) }
        nextFlower = distance + (clear ? 420 + random.unit() * 700 : 70)
    }
}

/// Small deterministic generator (xorshift): a seed always gives the same forest.
struct SeededRandom {
    var state: UInt64

    mutating func next() -> UInt64 {
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        return state
    }

    mutating func unit() -> CGFloat { CGFloat(next() >> 11) / CGFloat(UInt64(1) << 53) }
    mutating func index(_ count: Int) -> Int { min(Int(unit() * CGFloat(count)), count - 1) }
}
