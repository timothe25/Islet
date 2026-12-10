import AppKit
import Metal
import SceneKit
import SwiftUI

/// Real-time 3D model of the audio device that just connected, built procedurally
/// (no bundled assets) and lit like a product shot: physically based materials, a studio
/// environment for reflections, a key light and a rim light that outlines the shape
/// against the black island.
///
/// The SceneKit view only exists while the connection activity is on screen (~4 s), and
/// handles its own fade in/out (AppKit-backed views don't follow SwiftUI transitions).
struct DeviceModelView: NSViewRepresentable {
    var kind: AudioDeviceKind
    /// How long the activity stays on screen; the model bows out just before the end.
    var duration: TimeInterval

    func makeNSView(context: Context) -> SCNView {
        let view = SCNView(frame: .zero, options: [SCNView.Option.preferredRenderingAPI.rawValue: SCNRenderingAPI.metal.rawValue])
        view.backgroundColor = .clear
        view.antialiasingMode = .multisampling4X
        view.preferredFramesPerSecond = 60
        view.allowsCameraControl = false
        view.isPlaying = true
        view.scene = DeviceScene.make(kind: kind, duration: duration)
        return view
    }

    func updateNSView(_ view: SCNView, context: Context) {}

    static func dismantleNSView(_ view: SCNView, coordinator: ()) {
        view.isPlaying = false
        view.scene = nil
    }
}

/// Which model to show, derived from the device name and transport.
enum AudioDeviceKind {
    case earbuds        // open-fit buds with a stem
    case earbudsPro     // buds with silicone tips
    case overEar        // premium over-ear, aluminium cups
    case headphones     // generic over-ear headphones
    case speaker        // round smart / Bluetooth speaker
    case laptop         // built-in speakers
    case display        // HDMI / DisplayPort screen

    init(symbol: String, name: String) {
        let lowered = name.lowercased()
        switch symbol {
        case "airpods.max": self = .overEar
        case "airpods.pro": self = .earbudsPro
        case "airpods": self = .earbuds
        case "laptopcomputer": self = .laptop
        case "tv": self = .display
        case "beats.headphones": self = .headphones
        case "headphones":
            if ["buds", "earbud", "intra", "pods"].contains(where: lowered.contains) { self = .earbudsPro }
            else if ["speaker", "enceinte", "boom", "flip", "charge", "homepod", "sonos", "soundlink"].contains(where: lowered.contains) { self = .speaker }
            else { self = .headphones }
        default: self = .speaker
        }
    }
}

#if DEBUG
extension DeviceModelView {
    /// Snapshot helper: renders the model's resting pose offscreen, on black.
    static func debugRender(_ kind: AudioDeviceKind, size: CGFloat) -> NSImage {
        let renderer = SCNRenderer(device: MTLCreateSystemDefaultDevice(), options: nil)
        let scene = DeviceScene.make(kind: kind, duration: 4, animated: false)
        scene.background.contents = NSColor.black
        renderer.scene = scene
        renderer.pointOfView = scene.rootNode.childNodes.first { $0.camera != nil }
        return renderer.snapshot(atTime: 0, with: CGSize(width: size, height: size), antialiasingMode: .multisampling4X)
    }
}
#endif

// MARK: - Scene

private enum DeviceScene {
    static func make(kind: AudioDeviceKind, duration: TimeInterval, animated: Bool = true) -> SCNScene {
        let scene = SCNScene()
        scene.background.contents = NSColor.clear
        scene.lightingEnvironment.contents = studioEnvironment
        scene.lightingEnvironment.intensity = 1.5

        let camera = SCNCamera()
        camera.fieldOfView = 26
        camera.zNear = 0.1
        camera.zFar = 50
        let cameraNode = SCNNode()
        cameraNode.camera = camera
        cameraNode.position = SCNVector3(0, 0.35, 6.2)
        cameraNode.look(at: SCNVector3(0, 0, 0))
        scene.rootNode.addChildNode(cameraNode)
        addLights(to: scene.rootNode)

        let pivot = SCNNode()
        let model = build(kind)
        pivot.addChildNode(model)
        scene.rootNode.addChildNode(pivot)
        if animated {
            choreograph(pivot, duration: duration)
        } else {
            pivot.eulerAngles = SCNVector3(0.08, 0.42, 0)
        }
        return scene
    }

    private static func addLights(to root: SCNNode) {
        let key = SCNLight()
        key.type = .directional
        key.intensity = 900
        key.color = NSColor(white: 1, alpha: 1)
        let keyNode = SCNNode()
        keyNode.light = key
        keyNode.eulerAngles = SCNVector3(-0.7, -0.6, 0)
        root.addChildNode(keyNode)

        // Rim light from behind: draws a bright edge around the silhouette on black.
        let rim = SCNLight()
        rim.type = .directional
        rim.intensity = 1300
        rim.color = NSColor(srgbRed: 0.82, green: 0.9, blue: 1, alpha: 1)
        let rimNode = SCNNode()
        rimNode.light = rim
        rimNode.eulerAngles = SCNVector3(0.35, .pi * 0.92, 0)
        root.addChildNode(rimNode)

        let fill = SCNLight()
        fill.type = .ambient
        fill.intensity = 140
        let fillNode = SCNNode()
        fillNode.light = fill
        root.addChildNode(fillNode)
    }

    /// Entrance: drops in from the camera with a turn and a soft overshoot, then floats
    /// and slowly swings like a product on a turntable, and bows out before the island closes.
    private static func choreograph(_ node: SCNNode, duration: TimeInterval) {
        node.opacity = 0
        node.scale = SCNVector3(0.5, 0.5, 0.5)
        node.position = SCNVector3(0, 0.5, 0)
        node.eulerAngles = SCNVector3(0.25, -1.4, 0)

        func eased(_ action: SCNAction, _ mode: SCNActionTimingMode = .easeOut) -> SCNAction {
            action.timingMode = mode
            return action
        }

        let entrance = SCNAction.group([
            eased(.fadeIn(duration: 0.35)),
            .sequence([eased(.scale(to: 1.07, duration: 0.42)), eased(.scale(to: 1, duration: 0.28), .easeInEaseOut)]),
            eased(.move(to: SCNVector3(0, 0, 0), duration: 0.55)),
            eased(.rotateTo(x: 0.08, y: 0.42, z: 0, duration: 0.95)),
        ])
        let swing = SCNAction.repeatForever(.sequence([
            eased(.rotateBy(x: 0, y: -0.6, z: 0, duration: 2.6), .easeInEaseOut),
            eased(.rotateBy(x: 0, y: 0.6, z: 0, duration: 2.6), .easeInEaseOut),
        ]))
        let float = SCNAction.repeatForever(.sequence([
            eased(.moveBy(x: 0, y: 0.05, z: 0, duration: 1.5), .easeInEaseOut),
            eased(.moveBy(x: 0, y: -0.05, z: 0, duration: 1.5), .easeInEaseOut),
        ]))
        let exit = SCNAction.group([
            eased(.fadeOut(duration: 0.28), .easeIn),
            eased(.scale(to: 0.82, duration: 0.3), .easeIn),
            eased(.rotateBy(x: 0, y: 0.7, z: 0, duration: 0.3), .easeIn),
        ])

        node.runAction(entrance) {
            node.runAction(swing, forKey: "swing")
            node.runAction(float, forKey: "float")
        }
        node.runAction(.sequence([.wait(duration: max(duration - 0.42, 1)), exit]), forKey: "exit")
    }

    // MARK: Studio lighting environment

    /// Equirectangular "photo studio": dark walls with large soft boxes, which give the
    /// glossy and metallic materials their clean highlights.
    private static let studioEnvironment: NSImage = {
        let size = NSSize(width: 1024, height: 512)
        let image = NSImage(size: size)
        image.lockFocus()
        NSGradient(colors: [NSColor(white: 0.16, alpha: 1), NSColor(white: 0.04, alpha: 1)])?
            .draw(in: NSRect(origin: .zero, size: size), angle: -90)
        func softbox(_ rect: NSRect, _ brightness: CGFloat) {
            let path = NSBezierPath(roundedRect: rect, xRadius: 30, yRadius: 30)
            NSGradient(colors: [NSColor(white: brightness, alpha: 1), NSColor(white: brightness * 0.7, alpha: 1)])?
                .draw(in: path, angle: -90)
        }
        softbox(NSRect(x: 380, y: 330, width: 260, height: 130), 1.0)   // overhead
        softbox(NSRect(x: 120, y: 200, width: 120, height: 220), 0.85)  // left strip
        softbox(NSRect(x: 780, y: 200, width: 120, height: 220), 0.75)  // right strip
        softbox(NSRect(x: 0, y: 260, width: 60, height: 120), 0.6)      // behind
        image.unlockFocus()
        return image
    }()

    // MARK: Materials

    private static func material(_ color: NSColor, roughness: CGFloat, metalness: CGFloat = 0,
                                 clearCoat: CGFloat = 0, emission: Any? = nil) -> SCNMaterial {
        let material = SCNMaterial()
        material.lightingModel = .physicallyBased
        material.diffuse.contents = color
        material.roughness.contents = roughness
        material.metalness.contents = metalness
        if clearCoat > 0 {
            material.clearCoat.contents = clearCoat
            material.clearCoatRoughness.contents = 0.08
        }
        if let emission { material.emission.contents = emission }
        return material
    }

    private static let gloss = material(NSColor(white: 0.97, alpha: 1), roughness: 0.22, clearCoat: 0.8)
    private static let silicone = material(NSColor(white: 0.9, alpha: 1), roughness: 0.6)
    private static let grille = material(NSColor(white: 0.1, alpha: 1), roughness: 0.85)
    private static let chrome = material(NSColor(white: 0.85, alpha: 1), roughness: 0.15, metalness: 1)
    private static let aluminium = material(NSColor(srgbRed: 0.8, green: 0.81, blue: 0.83, alpha: 1), roughness: 0.32, metalness: 1)
    private static let darkAluminium = material(NSColor(srgbRed: 0.3, green: 0.31, blue: 0.33, alpha: 1), roughness: 0.34, metalness: 1)
    private static let knit = material(NSColor(white: 0.62, alpha: 1), roughness: 1)
    private static let cushion = material(NSColor(white: 0.18, alpha: 1), roughness: 0.95)
    private static let micCap = material(NSColor(white: 0.32, alpha: 1), roughness: 0.4, metalness: 0.7)
    private static let matteBlack = material(NSColor(white: 0.06, alpha: 1), roughness: 0.45, clearCoat: 0.3)

    // MARK: Models

    private static func build(_ kind: AudioDeviceKind) -> SCNNode {
        switch kind {
        case .earbuds: pair { bud(side: $0, pro: false) }
        case .earbudsPro: pair { bud(side: $0, pro: true) }
        case .overEar: overEar(premium: true)
        case .headphones: overEar(premium: false)
        case .speaker: speaker()
        case .laptop: laptop()
        case .display: display()
        }
    }

    /// Two buds facing each other, one slightly ahead, like a product photo.
    private static func pair(_ make: (CGFloat) -> SCNNode) -> SCNNode {
        let node = SCNNode()
        let left = make(-1)
        left.position = SCNVector3(-0.42, 0.05, 0.12)
        left.eulerAngles = SCNVector3(0.1, 0.5, 0.12)
        let right = make(1)
        right.position = SCNVector3(0.42, -0.05, -0.12)
        right.eulerAngles = SCNVector3(0.1, -0.5, -0.12)
        node.addChildNode(left)
        node.addChildNode(right)
        return node
    }

    /// One bud: a lathe-turned stem flowing into the head, an egg-shaped shell leaning into
    /// the ear, the speaker grille, an optical sensor, and the microphone end cap.
    private static func bud(side: CGFloat, pro: Bool) -> SCNNode {
        let node = SCNNode()

        let stemLength: CGFloat = pro ? 0.58 : 0.7
        let stemRadius: CGFloat = pro ? 0.118 : 0.112
        var profile: [CGPoint] = [CGPoint(x: 0, y: -stemLength), CGPoint(x: stemRadius * 0.9, y: -stemLength),
                                  CGPoint(x: stemRadius, y: -stemLength + 0.035), CGPoint(x: stemRadius, y: -0.02)]
        for i in 0...12 {
            let t = CGFloat(i) / 12
            profile.append(CGPoint(x: stemRadius + (0.15 - stemRadius) * (1 - pow(1 - t, 2.4)), y: -0.02 + 0.16 * t))
        }
        // The top stays inside the shell: only the stem's smooth flare shows.
        let body = SCNNode(geometry: lathe(profile + dome(from: CGPoint(x: 0.15, y: 0.14), height: 0.12), segments: 56))
        body.geometry?.materials = [gloss]
        body.eulerAngles = SCNVector3(0, 0, -0.07 * side)
        node.addChildNode(body)

        // The shell: a slightly flattened egg that leans into the ear.
        let shell = SCNNode(geometry: SCNSphere(radius: pro ? 0.3 : 0.3))
        shell.geometry?.materials = [gloss]
        shell.scale = SCNVector3(pro ? 1.12 : 1.22, pro ? 0.96 : 0.9, pro ? 0.98 : 0.94)
        shell.position = SCNVector3(-0.08 * side, 0.22, 0)
        shell.eulerAngles = SCNVector3(0, 0, 0.34 * side)
        node.addChildNode(shell)

        // Speaker grille facing the ear: a dark oval.
        let mesh = SCNNode(geometry: SCNCylinder(radius: 0.085, height: 0.03))
        mesh.geometry?.materials = [grille]
        mesh.scale = SCNVector3(1, 1, 1.35)
        mesh.eulerAngles = SCNVector3(0, 0, CGFloat.pi / 2 + 0.34 * side)
        mesh.position = SCNVector3(-0.39 * side, 0.15, 0.04)
        node.addChildNode(mesh)

        // Optical sensor dot on the inner face of the shell.
        let sensor = SCNNode(geometry: SCNSphere(radius: 0.028))
        sensor.geometry?.materials = [grille]
        sensor.scale = SCNVector3(1, 1, 0.4)
        sensor.position = SCNVector3(-0.12 * side, 0.3, 0.27)
        node.addChildNode(sensor)

        if pro {
            // Silicone tip (light grey) with its darker inner mesh, pointing into the ear.
            let tip = SCNNode(geometry: lathe([CGPoint(x: 0, y: 0), CGPoint(x: 0.12, y: 0)] + dome(from: CGPoint(x: 0.19, y: 0.02), height: 0.15), segments: 48))
            tip.geometry?.materials = [silicone]
            tip.eulerAngles = SCNVector3(0, 0, CGFloat.pi / 2 * side + 0.3 * side)
            tip.position = SCNVector3(-0.34 * side, 0.13, 0.05)
            node.addChildNode(tip)
            let tipMesh = SCNNode(geometry: SCNCylinder(radius: 0.07, height: 0.01))
            tipMesh.geometry?.materials = [grille]
            tipMesh.position = SCNVector3(0, 0.166, 0)
            tip.addChildNode(tipMesh)

            // Microphone mesh at the top of the stem: a flat black capsule.
            let stemMesh = SCNNode(geometry: SCNCapsule(capRadius: 0.035, height: 0.2))
            stemMesh.geometry?.materials = [grille]
            stemMesh.scale = SCNVector3(1, 1, 0.35)
            stemMesh.position = SCNVector3(0, -0.2, stemRadius - 0.004)
            body.addChildNode(stemMesh)

            // Pressure vent on the outer shell.
            let vent = SCNNode(geometry: SCNCapsule(capRadius: 0.025, height: 0.1))
            vent.geometry?.materials = [grille]
            vent.scale = SCNVector3(1, 1, 0.4)
            vent.eulerAngles = SCNVector3(0, 0, 0.5 * side)
            vent.position = SCNVector3(0.06 * side, 0.36, 0.25)
            node.addChildNode(vent)
        }

        // Microphone at the end of the stem.
        let cap = SCNNode(geometry: SCNCylinder(radius: stemRadius * 0.92, height: 0.03))
        cap.geometry?.materials = [micCap]
        cap.position = SCNVector3(0, -stemLength + 0.012, 0)
        body.addChildNode(cap)
        node.position = SCNVector3(0, 0.22, 0)
        return node
    }

    /// Over-ear headphones. Premium: thin steel rails with a knit canopy, telescoping arms,
    /// rounded-rectangle aluminium cups with knit cushions, a crown and a button.
    /// Classic: one padded black band and round cups.
    private static func overEar(premium: Bool) -> SCNNode {
        premium ? premiumOverEar() : classicHeadphones()
    }

    private static func arcShape(radius: CGFloat, thickness: CGFloat, from: CGFloat, to: CGFloat, depth: CGFloat) -> SCNGeometry {
        let path = NSBezierPath()
        path.appendArc(withCenter: .zero, radius: radius, startAngle: from, endAngle: to)
        path.appendArc(withCenter: .zero, radius: radius - thickness, startAngle: to, endAngle: from, clockwise: true)
        path.close()
        path.flatness = 0.003
        let shape = SCNShape(path: path, extrusionDepth: depth)
        shape.chamferRadius = min(thickness, depth) * 0.45
        return shape
    }

    private static func premiumOverEar() -> SCNNode {
        let node = SCNNode()
        let shellColor = aluminium

        // Two thin stainless rails…
        for z: CGFloat in [-0.17, 0.17] {
            let rail = SCNNode(geometry: arcShape(radius: 1.02, thickness: 0.035, from: 8, to: 172, depth: 0.04))
            rail.geometry?.materials = [chrome]
            rail.position = SCNVector3(0, -0.12, z)
            node.addChildNode(rail)
        }
        // …and the breathable knit canopy that rests on the head.
        let canopy = SCNNode(geometry: arcShape(radius: 0.95, thickness: 0.05, from: 22, to: 158, depth: 0.42))
        let mesh = material(NSColor(white: 0.72, alpha: 1), roughness: 1)
        mesh.diffuse.contents = fabricTexture
        mesh.diffuse.wrapS = .repeat
        mesh.diffuse.wrapT = .repeat
        mesh.diffuse.contentsTransform = SCNMatrix4MakeScale(30, 6, 1)
        canopy.geometry?.materials = [mesh]
        canopy.position = SCNVector3(0, -0.12, 0)
        node.addChildNode(canopy)

        for side: CGFloat in [-1, 1] {
            // Telescoping arm sliding out of the rail end, with a pivot above the cup.
            let arm = SCNNode(geometry: SCNCylinder(radius: 0.032, height: 0.36))
            arm.geometry?.materials = [chrome]
            arm.position = SCNVector3(1.0 * side, -0.1, 0)
            node.addChildNode(arm)
            let pivot = SCNNode(geometry: SCNSphere(radius: 0.055))
            pivot.geometry?.materials = [chrome]
            pivot.position = SCNVector3(1.0 * side, -0.29, 0)
            node.addChildNode(pivot)

            let cup = SCNNode(geometry: SCNBox(width: 0.34, height: 0.86, length: 0.72, chamferRadius: 0.17))
            cup.geometry?.materials = [shellColor]
            cup.position = SCNVector3(1.02 * side, -0.74, 0)
            node.addChildNode(cup)

            let cushion = SCNNode(geometry: SCNBox(width: 0.2, height: 0.8, length: 0.66, chamferRadius: 0.1))
            let knit = material(NSColor(white: 0.74, alpha: 1), roughness: 1)
            knit.diffuse.contents = fabricTexture
            knit.diffuse.wrapS = .repeat
            knit.diffuse.wrapT = .repeat
            knit.diffuse.contentsTransform = SCNMatrix4MakeScale(10, 10, 1)
            cushion.geometry?.materials = [knit]
            cushion.position = SCNVector3(0.8 * side, -0.74, 0)
            node.addChildNode(cushion)
        }

        // Crown and noise-control button on top of the right cup.
        let crown = SCNNode(geometry: SCNCylinder(radius: 0.065, height: 0.08))
        crown.geometry?.materials = [aluminium]
        crown.position = SCNVector3(1.02, -0.28, 0.2)
        node.addChildNode(crown)
        let button = SCNNode(geometry: SCNCapsule(capRadius: 0.03, height: 0.16))
        button.geometry?.materials = [aluminium]
        button.eulerAngles = SCNVector3(CGFloat.pi / 2, 0, 0)
        button.position = SCNVector3(1.02, -0.31, -0.16)
        node.addChildNode(button)

        node.scale = SCNVector3(0.86, 0.86, 0.86)
        node.position = SCNVector3(0, 0.36, 0)
        return node
    }

    private static func classicHeadphones() -> SCNNode {
        let node = SCNNode()
        let band = SCNNode(geometry: arcShape(radius: 1.0, thickness: 0.09, from: 12, to: 168, depth: 0.26))
        band.geometry?.materials = [matteBlack]
        band.position = SCNVector3(0, -0.15, 0)
        node.addChildNode(band)
        let pad = SCNNode(geometry: arcShape(radius: 0.92, thickness: 0.06, from: 50, to: 130, depth: 0.22))
        pad.geometry?.materials = [cushion]
        pad.position = SCNVector3(0, -0.15, 0)
        node.addChildNode(pad)

        for side: CGFloat in [-1, 1] {
            let slider = SCNNode(geometry: SCNBox(width: 0.06, height: 0.4, length: 0.12, chamferRadius: 0.02))
            slider.geometry?.materials = [chrome]
            slider.position = SCNVector3(0.97 * side, -0.2, 0)
            node.addChildNode(slider)

            let cup = SCNNode(geometry: lathe([CGPoint(x: 0, y: -0.13), CGPoint(x: 0.36, y: -0.13), CGPoint(x: 0.4, y: -0.08),
                                                CGPoint(x: 0.4, y: 0.06)] + dome(from: CGPoint(x: 0.4, y: 0.06), height: 0.08), segments: 56))
            cup.geometry?.materials = [matteBlack]
            cup.eulerAngles = SCNVector3(0, 0, -CGFloat.pi / 2 * side)
            cup.position = SCNVector3(1.0 * side, -0.66, 0)
            node.addChildNode(cup)

            let cushionRing = SCNNode(geometry: SCNTorus(ringRadius: 0.3, pipeRadius: 0.1))
            cushionRing.geometry?.materials = [cushion]
            cushionRing.eulerAngles = SCNVector3(0, 0, CGFloat.pi / 2)
            cushionRing.position = SCNVector3(0.82 * side, -0.66, 0)
            node.addChildNode(cushionRing)

            let badge = SCNNode(geometry: SCNCylinder(radius: 0.16, height: 0.015))
            badge.geometry?.materials = [chrome]
            badge.eulerAngles = SCNVector3(0, 0, CGFloat.pi / 2)
            badge.position = SCNVector3(1.15 * side, -0.66, 0)
            node.addChildNode(badge)
        }
        node.scale = SCNVector3(0.9, 0.9, 0.9)
        node.position = SCNVector3(0, 0.32, 0)
        return node
    }

    /// Round speaker: a lathe-turned fabric body flattened top and bottom, a glass top
    /// with a soft glow, on a small dark foot.
    private static func speaker() -> SCNNode {
        let node = SCNNode()
        let radius: CGFloat = 0.8
        let top: CGFloat = 0.5, bottom: CGFloat = -0.56
        var profile: [CGPoint] = [CGPoint(x: 0, y: bottom)]
        let start = asin(bottom / radius), end = asin(top / radius)
        for i in 0...32 {
            let a = start + (end - start) * CGFloat(i) / 32
            profile.append(CGPoint(x: radius * cos(a), y: radius * sin(a)))
        }
        profile.append(CGPoint(x: 0, y: top))
        let body = SCNNode(geometry: lathe(profile, segments: 72))
        let fabric = material(NSColor(white: 0.55, alpha: 1), roughness: 1)
        fabric.diffuse.contents = fabricTexture
        fabric.diffuse.wrapS = .repeat
        fabric.diffuse.wrapT = .repeat
        fabric.diffuse.contentsTransform = SCNMatrix4MakeScale(18, 9, 1)
        body.geometry?.materials = [fabric]
        node.addChildNode(body)

        let topRadius = sqrt(radius * radius - top * top)
        let glass = SCNNode(geometry: SCNCylinder(radius: topRadius * 0.97, height: 0.012))
        glass.geometry?.materials = [material(NSColor(white: 0.03, alpha: 1), roughness: 0.04, clearCoat: 1, emission: glowTexture)]
        glass.position = SCNVector3(0, top + 0.004, 0)
        node.addChildNode(glass)

        let foot = SCNNode(geometry: SCNCylinder(radius: 0.36, height: 0.05))
        foot.geometry?.materials = [matteBlack]
        foot.position = SCNVector3(0, bottom - 0.02, 0)
        node.addChildNode(foot)

        node.eulerAngles = SCNVector3(0.32, 0, 0)
        node.position = SCNVector3(0, -0.05, 0)
        return node
    }

    private static func laptop() -> SCNNode {
        let node = SCNNode()
        let base = SCNNode(geometry: SCNBox(width: 2.1, height: 0.07, length: 1.45, chamferRadius: 0.05))
        base.geometry?.materials = [darkAluminium]
        node.addChildNode(base)

        let keyboard = SCNNode(geometry: SCNBox(width: 1.75, height: 0.01, length: 0.6, chamferRadius: 0.01))
        keyboard.geometry?.materials = [grille]
        keyboard.position = SCNVector3(0, 0.04, -0.22)
        node.addChildNode(keyboard)
        let trackpad = SCNNode(geometry: SCNBox(width: 0.75, height: 0.005, length: 0.42, chamferRadius: 0.02))
        trackpad.geometry?.materials = [material(NSColor(srgbRed: 0.27, green: 0.28, blue: 0.3, alpha: 1), roughness: 0.25, metalness: 1)]
        trackpad.position = SCNVector3(0, 0.038, 0.4)
        node.addChildNode(trackpad)

        // Lid, hinged at the back edge, opened ~105°.
        let hinge = SCNNode()
        hinge.position = SCNVector3(0, 0.035, -0.72)
        hinge.eulerAngles = SCNVector3(-0.26, 0, 0)
        node.addChildNode(hinge)
        let lid = SCNNode(geometry: SCNBox(width: 2.1, height: 1.38, length: 0.04, chamferRadius: 0.04))
        lid.geometry?.materials = [darkAluminium]
        lid.position = SCNVector3(0, 0.69, 0)
        hinge.addChildNode(lid)
        let screen = SCNNode(geometry: SCNPlane(width: 1.96, height: 1.26))
        screen.geometry?.materials = [material(.black, roughness: 0.1, clearCoat: 1, emission: wallpaperTexture)]
        screen.position = SCNVector3(0, 0.69, 0.021)
        hinge.addChildNode(screen)
        // A tiny notch, of course.
        let notch = SCNNode(geometry: SCNBox(width: 0.2, height: 0.05, length: 0.004, chamferRadius: 0.015))
        notch.geometry?.materials = [material(.black, roughness: 0.4)]
        notch.position = SCNVector3(0, 1.3, 0.024)
        hinge.addChildNode(notch)

        node.scale = SCNVector3(0.78, 0.78, 0.78)
        node.position = SCNVector3(0, -0.35, 0)
        node.eulerAngles = SCNVector3(0.28, 0, 0)
        return node
    }

    private static func display() -> SCNNode {
        let node = SCNNode()
        let panel = SCNNode(geometry: SCNBox(width: 2.3, height: 1.35, length: 0.06, chamferRadius: 0.04))
        panel.geometry?.materials = [aluminium]
        panel.position = SCNVector3(0, 0.25, 0)
        node.addChildNode(panel)
        let screen = SCNNode(geometry: SCNPlane(width: 2.2, height: 1.25))
        screen.geometry?.materials = [material(.black, roughness: 0.1, clearCoat: 1, emission: wallpaperTexture)]
        screen.position = SCNVector3(0, 0.25, 0.031)
        node.addChildNode(screen)
        let stand = SCNNode(geometry: SCNBox(width: 0.5, height: 0.8, length: 0.05, chamferRadius: 0.02))
        stand.geometry?.materials = [aluminium]
        stand.position = SCNVector3(0, -0.6, -0.12)
        stand.eulerAngles = SCNVector3(-0.2, 0, 0)
        node.addChildNode(stand)
        let foot = SCNNode(geometry: SCNBox(width: 0.5, height: 0.03, length: 0.55, chamferRadius: 0.012))
        foot.geometry?.materials = [aluminium]
        foot.position = SCNVector3(0, -0.98, -0.05)
        node.addChildNode(foot)
        node.scale = SCNVector3(0.8, 0.8, 0.8)
        return node
    }

    // MARK: Geometry

    /// Quarter-ellipse from a rim point up to the axis: closes a lathe profile with a dome.
    private static func dome(from rim: CGPoint, height: CGFloat, steps: Int = 14) -> [CGPoint] {
        (1...steps).map { i in
            let a = CGFloat(i) / CGFloat(steps) * .pi / 2
            return CGPoint(x: rim.x * cos(a), y: rim.y + height * sin(a))
        }
    }

    /// Surface of revolution around the Y axis from a 2D profile (x = radius, y = height),
    /// with smooth normals and UVs (u around, v along the profile).
    private static func lathe(_ profile: [CGPoint], segments: Int) -> SCNGeometry {
        var vertices: [SCNVector3] = []
        var normals: [SCNVector3] = []
        var uvs: [CGPoint] = []
        var indices: [Int32] = []

        // Profile length for UVs, and per-point 2D normals from neighbouring tangents.
        var lengths: [CGFloat] = [0]
        for i in 1..<profile.count {
            lengths.append(lengths[i - 1] + hypot(profile[i].x - profile[i - 1].x, profile[i].y - profile[i - 1].y))
        }
        let total = max(lengths.last ?? 1, 0.0001)
        let normals2D: [CGPoint] = profile.indices.map { i in
            let prev = profile[max(i - 1, 0)], next = profile[min(i + 1, profile.count - 1)]
            let tx = next.x - prev.x, ty = next.y - prev.y
            let length = max(hypot(tx, ty), 0.0001)
            return CGPoint(x: ty / length, y: -tx / length)
        }

        for s in 0...segments {
            let angle = CGFloat(s) / CGFloat(segments) * .pi * 2
            let c = cos(angle), sn = sin(angle)
            for (i, point) in profile.enumerated() {
                vertices.append(SCNVector3(point.x * c, point.y, point.x * sn))
                let n = normals2D[i]
                normals.append(SCNVector3(n.x * c, n.y, n.x * sn))
                uvs.append(CGPoint(x: CGFloat(s) / CGFloat(segments), y: lengths[i] / total))
            }
        }
        let rows = profile.count
        for s in 0..<segments {
            for i in 0..<(rows - 1) {
                let a = Int32(s * rows + i), b = Int32((s + 1) * rows + i)
                indices += [a, a + 1, b, b, a + 1, b + 1]
            }
        }
        let geometry = SCNGeometry(sources: [SCNGeometrySource(vertices: vertices),
                                             SCNGeometrySource(normals: normals),
                                             SCNGeometrySource(textureCoordinates: uvs)],
                                   elements: [SCNGeometryElement(indices: indices, primitiveType: .triangles)])
        return geometry
    }

    // MARK: Procedural textures

    /// Fine woven dots for speaker fabric.
    private static let fabricTexture: NSImage = {
        let size = NSSize(width: 64, height: 64)
        let image = NSImage(size: size)
        image.lockFocus()
        NSColor(white: 0.5, alpha: 1).setFill()
        NSRect(origin: .zero, size: size).fill()
        NSColor(white: 0.38, alpha: 1).setFill()
        for y in stride(from: 0, to: 64, by: 8) {
            for x in stride(from: (y / 8) % 2 == 0 ? 0 : 4, to: 64, by: 8) {
                NSBezierPath(ovalIn: NSRect(x: x, y: y, width: 4, height: 4)).fill()
            }
        }
        image.unlockFocus()
        return image
    }()

    /// Soft multicolour swirl for the speaker's glass top.
    private static let glowTexture: NSImage = {
        let size = NSSize(width: 256, height: 256)
        let image = NSImage(size: size)
        image.lockFocus()
        NSColor.black.setFill()
        NSRect(origin: .zero, size: size).fill()
        let colors: [(NSColor, NSPoint)] = [
            (NSColor(srgbRed: 0.35, green: 0.5, blue: 1, alpha: 0.9), NSPoint(x: 100, y: 150)),
            (NSColor(srgbRed: 0.85, green: 0.35, blue: 0.9, alpha: 0.8), NSPoint(x: 160, y: 110)),
            (NSColor(srgbRed: 0.3, green: 0.85, blue: 0.9, alpha: 0.7), NSPoint(x: 120, y: 90)),
        ]
        for (color, center) in colors {
            NSGradient(colors: [color, color.withAlphaComponent(0)])?
                .draw(fromCenter: center, radius: 0, toCenter: center, radius: 70, options: [])
        }
        image.unlockFocus()
        return image
    }()

    /// Blue abstract wallpaper for screens.
    private static let wallpaperTexture: NSImage = {
        let size = NSSize(width: 320, height: 200)
        let image = NSImage(size: size)
        image.lockFocus()
        NSGradient(colors: [NSColor(srgbRed: 0.05, green: 0.12, blue: 0.32, alpha: 1),
                            NSColor(srgbRed: 0.2, green: 0.45, blue: 0.85, alpha: 1)])?
            .draw(in: NSRect(origin: .zero, size: size), angle: 35)
        NSGradient(colors: [NSColor(srgbRed: 0.6, green: 0.8, blue: 1, alpha: 0.55), NSColor(srgbRed: 0.6, green: 0.8, blue: 1, alpha: 0)])?
            .draw(fromCenter: NSPoint(x: 210, y: 70), radius: 0, toCenter: NSPoint(x: 210, y: 70), radius: 120, options: [])
        image.unlockFocus()
        return image
    }()
}
