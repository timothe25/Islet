import AppKit

/// Pixel art of "Crabe Express", drawn for Islet: each sprite is a small map of letters
/// (one per pixel, see `palette`), turned once into an image that Core Animation then
/// moves around without ever redrawing it. Light comes from the upper left.
@MainActor
enum GameSprites {
    typealias RGB = (UInt8, UInt8, UInt8)

    /// Points per pixel.
    static let pixel: CGFloat = 2

    private static let palette: [Character: RGB] = [
        "W": (0xFF, 0xFF, 0xFF), "K": (0x24, 0x1B, 0x2F), "k": (0x24, 0x1B, 0x2F),
        "R": (0xF2, 0x5C, 0x3D), "L": (0xFF, 0x9A, 0x6E), "D": (0xB8, 0x36, 0x2A),
        "C": (0xD9, 0xA0, 0x62), "c": (0xA8, 0x6B, 0x3C), "d": (0x74, 0x45, 0x28),
        "N": (0xFF, 0xB3, 0xD6), "M": (0xE8, 0x5B, 0xA6), "m": (0xA8, 0x32, 0x78),
        "Y": (0xFF, 0xE8, 0xB8), "y": (0xFF, 0xD9, 0x7A),
        "G": (0xFF, 0xCF, 0x55), "O": (0xFF, 0xA5, 0x2B),
        "j": (0x3F, 0x7C, 0xE8), "S": (0xDC, 0xE3, 0xEC),
        "E": (0x1F, 0x7A, 0x4C), "e": (0x6F, 0xD0, 0x6A),
    ]

    // MARK: - Crabs

    /// Every pose of a crab.
    struct Look {
        let run: [CGImage]
        let air: CGImage
        let flat: [CGImage]
        let dazed: CGImage
    }

    static func look(_ skin: GameSkin) -> Look { looks[skin]! }

    private static let looks: [GameSkin: Look] = [
        .red: look([:], hat: []),
        .fern: look(["R": (0xB4, 0xE6, 0x3C), "L": (0xF0, 0xFF, 0xA0), "D": (0x6B, 0x9C, 0x22)],
                    hat: [".eeE..", "eeEeeE", "E.EE.E"]),
        .lagoon: look(["R": (0x3D, 0xA5, 0xE8), "L": (0x9C, 0xE6, 0xFF), "D": (0x24, 0x62, 0xB0)],
                      hat: ["..NN..", "N.WW.N", "MNWWNM"]),
        .orchid: look(["R": (0xD9, 0x5F, 0xC0), "L": (0xFF, 0xB5, 0xEA), "D": (0x8A, 0x33, 0x92)],
                      hat: [".WNNW.", "WNGGNW", ".WNNW."]),
        .sun: look(["R": (0xFF, 0xBE, 0x3D), "L": (0xFF, 0xF0, 0x9E), "D": (0xD0, 0x7A, 0x1E)],
                   hat: ["O.OO.O", ".OddO.", "OOddOO"]),
        .firefly: look(["R": (0x4B, 0x46, 0x9C), "L": (0x7F, 0xF5, 0xC8), "D": (0x2C, 0x28, 0x66)],
                       hat: ["..yy..", ".yWWy.", "..yy.."]),
    ]

    /// The same crab in other colours, with something growing between its eyes.
    private static func look(_ colors: [Character: RGB], hat: [String]) -> Look {
        let shell = palette.merging(colors) { $1 }
        func pose(_ rows: [String], top: Int) -> CGImage {
            guard !hat.isEmpty else { return image(rows, shell) }
            // The hat rises above the eyes; its stem comes down to the shell (row `top`).
            var all = [[Character]](repeating: Array(repeating: ".", count: 18), count: hat.count) + rows.map(Array.init)
            for (y, line) in hat.enumerated() {
                for (x, letter) in line.enumerated() { all[y][6 + x] = letter }
            }
            for y in hat.count..<(hat.count + top) { all[y][8] = "E"; all[y][9] = "e" }
            let flower = palette
            return draw(width: 18, height: all.count) { x, y in
                y < hat.count ? flower[all[y][x]] : shell[all[y][x]]
            }
        }
        return Look(run: [pose(crab_runA, top: 4), pose(crab_runB, top: 4)], air: pose(crab_jump, top: 4),
                    flat: [pose(crab_flatA, top: 1), pose(crab_flatB, top: 1)], dazed: pose(crab_dazed, top: 4))
    }

    private static let crab_runA = [
        "......WW..WW......",
        "......WK..WK......",
        ".RR....D..D....RR.",
        "RR.R...D..D...R.RR",
        "RRRR.RRRRRRRR.RRRR",
        ".RR.RLLRRRRRRR.RR.",
        "..RRRLRRRRRRRRRR..",
        "....RRRRRRRRRR....",
        "....DRRRRRRRRD....",
        "...D.DDDDDDDD.D...",
        "..D..D.D..D.D..D..",
        ".D..D..D..D..D..D.",
    ]
    private static let crab_runB = [
        "......WW..WW......",
        "......WK..WK......",
        "..RR...D..D...RR..",
        ".RR.R..D..D..R.RR.",
        "RRRR.RRRRRRRR.RRRR",
        ".RR.RLLRRRRRRR.RR.",
        "..RRRLRRRRRRRRRR..",
        "....RRRRRRRRRR....",
        "....DRRRRRRRRD....",
        "....DDDDDDDDDD....",
        "...D.D.D..D.D.D...",
        "...D..D.DD.D..D...",
    ]
    private static let crab_jump = [
        ".RR...WW..WW...RR.",
        "RR.R..WK..WK..R.RR",
        "RRRR...D..D...RRRR",
        ".RR....D..D....RR.",
        "..RR.RRRRRRRR.RR..",
        "...RRLLRRRRRRRR...",
        "....RLRRRRRRRR....",
        "....RRRRRRRRRR....",
        "....DRRRRRRRRD....",
        "....DDDDDDDDDD....",
        "...DD.DD..DD.DD...",
        "..................",
    ]
    private static let crab_flatA = [
        ".....WK....WK.....",
        "RR..RRRRRRRRRR..RR",
        "R.RRRLLRRRRRRRRR.R",
        "RRRRRLRRRRRRRRRRRR",
        ".RR.DRRRRRRRRD.RR.",
        "..D.DDDDDDDDDD.D..",
        ".D.D.D.D..D.D.D.D.",
    ]
    private static let crab_flatB = [
        ".....WK....WK.....",
        ".RR.RRRRRRRRRR.RR.",
        "RR.RRLLRRRRRRRR.RR",
        "RRRRRLRRRRRRRRRRRR",
        ".RR.DRRRRRRRRD.RR.",
        "...DDDDDDDDDDDD...",
        "..D.D.D.DD.D.D.D..",
    ]
    private static let crab_dazed = [
        "......KK..KK......",
        "......WW..WW......",
        ".RR....D..D....RR.",
        "RR.R...D..D...R.RR",
        "RRRR.RRRRRRRR.RRRR",
        ".RR.RLLRRRRRRR.RR.",
        "..RRRLRRRRRRRRRR..",
        "....RRRRRRRRRR....",
        "....DRRRRRRRRD....",
        "...DDDDDDDDDDDD...",
        "..D.D.D....D.D.D..",
        "..D..D......D..D..",
    ]

    // MARK: - What lies in the forest

    private static let thornMap = [
        "R...R..R..",
        ".R..RR..R.",
        ".LR.LR.RR.",
        "R.LRLRRR.R",
        ".RLLRRRRR.",
        "E.RLRRRD.E",
        ".EeRRRDeE.",
        "..EeEeEE..",
    ]
    private static let pitcher_ = [
        "...EEE..",
        "..EeeEE.",
        ".MMMMMm.",
        ".mKKKKm.",
        ".NMMMMm.",
        ".NMyMMm.",
        ".NMMyMm.",
        ".NyMMMm.",
        ".NMMyMm.",
        "..NMMm..",
        "..NMMm..",
        "...Nm...",
        "...Ee...",
        "eE.Ee.Ee",
        ".EeEEeE.",
    ]
    private static let stump_ = [
        "......CCCCCC.....",
        "...CCYYYYYYYYcc..",
        "..CYYccccccYYYcd.",
        "..CYcYYYYYcYYYcd.",
        "..dCYYccYYYYYcdd.",
        "..cddccccccccddd.",
        "..cccdccccdccddd.",
        "OOcccdccccdccddd.",
        "YYccccdcccdccdOO.",
        "..eccccccdcccdYY.",
        ".eeecccccdccddd..",
        ".ecccdcccccdcddee",
        "eeccccdcccccdddde",
    ]
    private static let macawUp_ = [
        ".......jj.......",
        "......Gjj.......",
        "......RGjj......",
        "..RR..RGjjj.....",
        ".RWWR.RRGjj.....",
        "KKWkRRRRRGj.....",
        "KRRRRRRRRRRRjjj.",
        "...RRRRRRRRDDjjj",
        ".....DDDDD......",
        "................",
    ]
    private static let macawDown_ = [
        "................",
        "................",
        "................",
        "..RR............",
        ".RWWR...........",
        "KKWkRRRRRRR.....",
        "KRRRRRRRRRRRjjj.",
        "...RRRRGGRRDDjjj",
        ".....DRGjjj.....",
        ".......Gjj......",
    ]
    private static let flower_ = [
        "..WWW..",
        ".WWNWW.",
        "WWGGGWW",
        "WNGOGNW",
        "WWGGGWW",
        ".WWNWW.",
        "..WWW..",
    ]
    static let thorn = image(thornMap)
    static let thorns = image(thornMap.map { String($0.dropLast()) + $0 })
    static let pitcher = image(pitcher_)
    static let stump = image(stump_)
    static let macawUp = image(macawUp_)
    static let macawDown = image(macawDown_)
    static let flower = image(flower_)
    static let cloud = image([
        ".......WWWW.........",
        "....WWWWWWWW.WWW....",
        "..WWWWWWWWWWWWWWWW..",
        "WWWWWWWWWWWWWWWWWWWW",
        ".SSSSSSSSSSSSSSSSSS.",
    ])



    static func size(_ image: CGImage) -> CGSize {
        CGSize(width: CGFloat(image.width) * pixel, height: CGFloat(image.height) * pixel)
    }

    private static func image(_ rows: [String], _ colors: [Character: RGB] = palette) -> CGImage {
        let map = rows.map(Array.init)
        return draw(width: map.map(\.count).max() ?? 1, height: map.count) { x, y in
            x < map[y].count ? colors[map[y][x]] : nil
        }
    }

    // MARK: - Sky

    /// Bands of colour that melt into each other through a checkered dither, top to bottom.
    static func sky(_ stops: [Int], height: Int) -> CGImage {
        let bayer = [0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5]
        let bands = 9.0
        return draw(width: 32, height: max(height, 2)) { x, y in
            let place = Double(y) / Double(height - 1) * bands
            let threshold = (Double(bayer[(y % 4) * 4 + x % 4]) + 0.5) / 16
            let band = min(floor(place) + (place - floor(place) > threshold ? 1 : 0), bands) / bands
            let spot = band * Double(stops.count - 1)
            let index = min(Int(spot), stops.count - 2), part = spot - Double(index)
            func channel(_ shift: Int) -> UInt8 {
                let from = Double(stops[index] >> shift & 255), to = Double(stops[index + 1] >> shift & 255)
                return UInt8(from + (to - from) * part)
            }
            return (channel(16), channel(8), channel(0))
        }
    }

    static let sun = sunImage(light: (0xFF, 0xF6, 0xB8), plain: (0xFF, 0xDD, 0x5E), dark: (0xF7, 0xB5, 0x3A))
    static let eveningSun = sunImage(light: (0xFF, 0xDA, 0x8A), plain: (0xFF, 0xA0, 0x4A), dark: (0xEE, 0x6C, 0x3C))

    /// A shaded disc, and eight stubby rays.
    private static func sunImage(light: (UInt8, UInt8, UInt8), plain: (UInt8, UInt8, UInt8), dark: (UInt8, UInt8, UInt8)) -> CGImage {
        draw(width: 21, height: 21) { x, y in
            let dx = x - 10, dy = y - 10, square = dx * dx + dy * dy
            if square <= 42 {
                if (dx + 2) * (dx + 2) + (dy + 2) * (dy + 2) <= 12 { return light }
                return (dx + 2) * (dx + 2) + (dy + 2) * (dy + 2) <= 44 ? plain : dark
            }
            let straight = (dx == 0 || dy == 0) && max(abs(dx), abs(dy)) >= 9
            let slanted = abs(dx) == abs(dy) && abs(dx) == 7
            return straight || slanted ? plain : nil
        }
    }

    /// Lit from the upper left, with three craters.
    static let moon = draw(width: 13, height: 13) { x, y in
        let dx = x - 6, dy = y - 6
        guard dx * dx + dy * dy <= 42 else { return nil }
        let craters = [(4, 4, 2), (8, 7, 3), (4, 9, 1)]
        if craters.contains(where: { (x - $0.0) * (x - $0.0) + (y - $0.1) * (y - $0.1) <= $0.2 }) { return (0xC3, 0xBF, 0xA6) }
        return (dx + 2) * (dx + 2) + (dy + 2) * (dy + 2) <= 44 ? (0xF7, 0xF4, 0xDE) : (0xD2, 0xCE, 0xB6)
    }

    // MARK: - Rainforest

    /// The ground, one repeating tile: moss hanging over dark earth, roots and pebbles.
    static let groundTile = draw(width: 80, height: 14) { x, y in
        let blade = [3, 4, 3, 5, 4, 3, 4, 6, 4, 3][(x * 7 + x / 10) % 10]
        if y == 0 { return (x * 5) % 7 < 3 ? (0xB6, 0xEE, 0x7C) : (0x86, 0xD6, 0x66) }
        if y < blade - 1 { return (0x55, 0xB4, 0x57) }
        if y < blade { return (0x2F, 0x86, 0x4C) }
        if y == blade { return (0x46, 0x2B, 0x24) }
        if (x * 11 + y * 29) % 97 < 2 { return (0xB0, 0x8A, 0x66) }
        if (x * 7 + y * 13) % 31 < 3 { return (0x57, 0x38, 0x2C) }
        return (0x6E, 0x48, 0x34)
    }

    /// Treetops lost in the mist, one repeating tile: round crowns of three sizes.
    static let farForest: CGImage = {
        let crowns = [(6, 19, 10), (24, 14, 12), (44, 21, 9), (60, 13, 13), (82, 19, 11), (100, 15, 12), (119, 18, 10)]
        return foliage(width: 128, height: 42, crowns: crowns, light: (0xA5, 0xDB, 0xB4), plain: (0x7F, 0xC4, 0xA4), dark: (0x69, 0xB0, 0x97), flowers: [])
    }()

    /// The undergrowth, one repeating tile: bushes in flower.
    static let undergrowth: CGImage = {
        let crowns = [(4, 11, 8), (17, 14, 7), (31, 9, 9), (47, 13, 8), (61, 10, 8), (76, 14, 7), (89, 10, 9)]
        let flowers: [(Int, Int, RGB)] = [(6, 8, (0xFF, 0x8F, 0xC4)), (20, 13, (0xFF, 0xD9, 0x5C)), (33, 6, (0xF7, 0xF4, 0xFF)), (38, 13, (0xFF, 0x8F, 0xC4)),
                                          (50, 11, (0xC9, 0x9B, 0xFF)), (63, 7, (0xFF, 0xD9, 0x5C)), (78, 13, (0xF7, 0xF4, 0xFF)), (91, 8, (0xFF, 0x8F, 0xC4))]
        return foliage(width: 96, height: 24, crowns: crowns, light: (0x7E, 0xCF, 0x74), plain: (0x46, 0xA2, 0x5E), dark: (0x2F, 0x83, 0x52), flowers: flowers, leaves: fronds(width: 96, height: 24, plants: [(12, 21), (42, 17), (70, 22)]))
    }()

    /// Tall plants with arching leaves, as lit (true) and shaded pixels of a repeating tile:
    /// from the foot (x), blades that rise to a height and bend over on both sides.
    private static func fronds(width: Int, height: Int, plants: [(Int, Int)]) -> [Int: Bool] {
        var pixels: [Int: Bool] = [:]
        for (foot, tall) in plants {
            for (reach, rise) in [(-15.0, 0.62), (15.0, 0.62), (-10.0, 0.9), (10.0, 0.9), (-3.0, 1.0), (4.0, 1.0)] {
                for step in 0...60 {
                    let t = Double(step) / 60
                    // Up first, then over: the tip hangs a little.
                    let x = Double(foot) + reach * t
                    let y = Double(height) - Double(tall) * rise * sin(t * 2.1) / 1.0
                    // A broad leaf, pointed at both ends.
                    let half = Int((sin(t * .pi) * 1.9).rounded())
                    for offset in -half...half {
                        let row = Int(y) + offset
                        guard row >= 0, row < height else { continue }
                        let column = ((Int(x.rounded()) % width) + width) % width
                        pixels[row * width + column] = offset < 0 || half == 0
                    }
                }
            }
        }
        return pixels
    }

    /// Overlapping crowns (centre, radius) lit from the upper left, solid down to the ground.
    private static func foliage(width: Int, height: Int, crowns: [(Int, Int, Int)], light: RGB, plain: RGB, dark: RGB,
                                flowers: [(Int, Int, RGB)], leaves: [Int: Bool] = [:]) -> CGImage {
        draw(width: width, height: height) { x, y in
            for flower in flowers {
                let dx = abs(x - flower.0), dy = abs(y - flower.1)
                if dx + dy == 0 { return (0xFF, 0xC2, 0x3D) }
                if dx + dy == 1 { return flower.2 }
            }
            if let lit = leaves[y * width + x] { return lit ? (0x9B, 0xE0, 0x6E) : (0x3A, 0x9A, 0x52) }
            var found: RGB?
            for crown in crowns {
                // The tile repeats: a crown may stick out on either side.
                for shift in [-width, 0, width] {
                    let dx = x - crown.0 - shift, dy = y - crown.1, square = dx * dx + dy * dy
                    guard square <= crown.2 * crown.2 else { continue }
                    let lit = (dx + 3) * (dx + 3) + (dy + 4) * (dy + 4)
                    let leaf = (x * 7 + y * 11) % 13
                    if square > (crown.2 - 1) * (crown.2 - 1), dy < 0, dx < 3 { found = light }
                    else if lit < crown.2 * crown.2 / 5 { found = leaf < 6 ? light : plain }
                    else { found = lit > crown.2 * crown.2 && (leaf < 8 || dy > 3) ? dark : (leaf < 2 ? light : plain) }
                }
            }
            if let found { return found }
            return y > crowns.map(\.1).max()! ? ((x * 7 + y * 19) % 11 < 3 ? plain : dark) : nil
        }
    }

    /// A giant trunk, taller than the scene: buttress roots, a creeper in flower around it.
    static let tree = draw(width: 34, height: 78) { x, y in
        let foot = max(0, y - 56)
        let half = 5 + foot * foot / 44
        let dx = x - 17
        // The creeper winds in front of the trunk.
        let wind = Int((sin(Double(y) / 6) * 6).rounded())
        if y < 66, abs(dx - wind) <= 0 || (y % 5 == 0 && abs(dx - wind) <= 2) {
            if y % 15 == 5, abs(dx - wind) <= 1 { return dx == wind ? (0xFF, 0xD9, 0x5C) : (0xFF, 0x8F, 0xC4) }
            return y % 5 == 0 ? (0x7E, 0xCF, 0x74) : (0x3B, 0x94, 0x58)
        }
        guard abs(dx) <= half else { return nil }
        // Folds of the roots.
        if foot > 5, (abs(dx) * 3 + 2) % 8 < 2, abs(dx) > 2 { return (0x5F, 0x45, 0x40) }
        if dx <= -half + 1 { return (0xB4, 0x90, 0x72) }
        if dx >= half - 2 { return (0x6A, 0x4E, 0x46) }
        return (x * 5 + y / 3 * 7) % 9 < 2 ? (0x7D, 0x5E, 0x50) : (0x93, 0x71, 0x5C)
    }

    /// Leaves and lianas hanging from the top of the scene, one repeating tile.
    static let canopy = draw(width: 160, height: 32) { x, y in
        let turn = Double(x) / 160 * 2 * .pi
        let edge = 6 + Int((sin(turn * 2) * 2 + sin(turn * 5 + 1) * 1.5).rounded()) + [0, 1, 2, 3, 2, 1][x % 6]
        if y < edge {
            if y >= edge - 1 { return (0x5F, 0xB8, 0x62) }
            return (x * 7 + y * 11) % 13 < 3 ? (0x3E, 0x99, 0x58) : (0x24, 0x70, 0x4A)
        }
        // Lianas: a string, leaves on alternate sides, a flower at the tip.
        for (place, length, petal) in [(14, 19, (0xFF, 0x8F, 0xC4)), (43, 27, (0xFF, 0xD9, 0x5C)), (71, 15, (0xC9, 0x9B, 0xFF)),
                                       (104, 24, (0xFF, 0x8F, 0xC4)), (139, 18, (0xF7, 0xF4, 0xFF))] as [(Int, Int, RGB)] {
            let dx = x - place
            let tip = abs(dx) + abs(y - length)
            if tip == 0 { return (0xFF, 0xC2, 0x3D) }
            if tip == 1 { return petal }
            if y < length, dx == 0 { return (0x2F, 0x83, 0x52) }
            if y < length - 1, (y % 6 == 1 && (dx == 1 || dx == 2)) || (y % 6 == 4 && (dx == -1 || dx == -2)) { return (0x5F, 0xB8, 0x62) }
        }
        return nil
    }

    /// The same picture in the blue shade of the evening.
    static func shaded(_ image: CGImage) -> CGImage {
        let area = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.interpolationQuality = .none
        context.draw(image, in: area)
        context.setBlendMode(.sourceAtop)
        context.setFillColor(CGColor(srgbRed: 0.07, green: 0.11, blue: 0.32, alpha: 0.62))
        context.fill(area)
        return context.makeImage()!
    }

    private static func draw(width: Int, height: Int, _ color: (Int, Int) -> (UInt8, UInt8, UInt8)?) -> CGImage {
        var data = [UInt8](repeating: 0, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                guard let (r, g, b) = color(x, y) else { continue }
                let i = (y * width + x) * 4
                data[i] = r; data[i + 1] = g; data[i + 2] = b; data[i + 3] = 255
            }
        }
        let provider = CGDataProvider(data: Data(data) as CFData)!
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
    }

    /// `tile` repeated until it covers `width` points plus one tile (to scroll seamlessly).
    static func strip(_ tile: CGImage, covering width: CGFloat) -> CGImage {
        let count = Int(ceil(width / (CGFloat(tile.width) * pixel))) + 1
        let context = CGContext(data: nil, width: tile.width * count, height: tile.height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.interpolationQuality = .none
        for index in 0..<count {
            context.draw(tile, in: CGRect(x: index * tile.width, y: 0, width: tile.width, height: tile.height))
        }
        return context.makeImage()!
    }
}
