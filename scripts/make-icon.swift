// Renders Islet's app icon into an .iconset folder (then converted with `iconutil`).
// Usage: swift scripts/make-icon.swift <output.iconset>
import AppKit

let output = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.iconset")
try? FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

func render(size: Int) -> Data? {
    guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
                                     bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                     colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
          let context = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    let cg = context.cgContext
    let s = CGFloat(size)

    // Apple icon grid: 824/1024 body, ~185/1024 corner radius.
    let inset = s * 100 / 1024
    let body = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let radius = s * 185 / 1024
    let bodyPath = CGPath(roundedRect: body, cornerWidth: radius, cornerHeight: radius, transform: nil)

    // Drop shadow
    cg.saveGState()
    cg.setShadow(offset: CGSize(width: 0, height: -s * 0.012), blur: s * 0.03,
                 color: NSColor.black.withAlphaComponent(0.35).cgColor)
    cg.addPath(bodyPath)
    cg.setFillColor(NSColor.black.cgColor)
    cg.fillPath()
    cg.restoreGState()

    // Background: deep navy to steel blue, lit from the top.
    cg.saveGState()
    cg.addPath(bodyPath)
    cg.clip()
    let rgb = CGColorSpaceCreateDeviceRGB()
    let colors = [
        NSColor(srgbRed: 0.27, green: 0.47, blue: 0.70, alpha: 1).cgColor,
        NSColor(srgbRed: 0.10, green: 0.20, blue: 0.36, alpha: 1).cgColor,
        NSColor(srgbRed: 0.04, green: 0.08, blue: 0.16, alpha: 1).cgColor,
    ] as CFArray
    let gradient = CGGradient(colorsSpace: rgb, colors: colors, locations: [0, 0.55, 1])!
    cg.drawLinearGradient(gradient, start: CGPoint(x: body.midX, y: body.maxY),
                          end: CGPoint(x: body.midX, y: body.minY), options: [])

    // The island: a plain black pill hanging from the top edge.
    let islandWidth = s * 0.50, islandHeight = s * 0.155
    let island = CGRect(x: body.midX - islandWidth / 2, y: body.maxY - s * 0.13 - islandHeight,
                        width: islandWidth, height: islandHeight)
    let islandPath = CGPath(roundedRect: island, cornerWidth: islandHeight / 2, cornerHeight: islandHeight / 2, transform: nil)

    // Soft, cool glow under the pill.
    cg.saveGState()
    cg.setShadow(offset: CGSize(width: 0, height: -s * 0.018), blur: s * 0.07,
                 color: NSColor(srgbRed: 0.55, green: 0.78, blue: 1.0, alpha: 0.32).cgColor)
    cg.addPath(islandPath)
    cg.setFillColor(NSColor.black.cgColor)
    cg.fillPath()
    cg.restoreGState()

    // Hairline rim, brighter at the bottom where the light catches it.
    cg.saveGState()
    cg.addPath(islandPath)
    cg.setLineWidth(max(1, s * 0.006))
    cg.replacePathWithStrokedPath()
    cg.clip()
    let rimColors = [
        NSColor(srgbRed: 0.62, green: 0.82, blue: 1.0, alpha: 0.05).cgColor,
        NSColor(srgbRed: 0.62, green: 0.82, blue: 1.0, alpha: 0.55).cgColor,
    ] as CFArray
    let rim = CGGradient(colorsSpace: rgb, colors: rimColors, locations: [0, 1])!
    cg.drawLinearGradient(rim, start: CGPoint(x: island.midX, y: island.maxY),
                          end: CGPoint(x: island.midX, y: island.minY), options: [])
    cg.restoreGState()

    // Camera lens, slightly right of center like on iPhone.
    let lens = islandHeight * 0.30
    let lensRect = CGRect(x: island.maxX - islandHeight * 0.5 - lens / 2, y: island.midY - lens / 2, width: lens, height: lens)
    cg.addEllipse(in: lensRect)
    cg.setFillColor(NSColor(srgbRed: 0.09, green: 0.13, blue: 0.22, alpha: 1).cgColor)
    cg.fillPath()
    let glint = lens * 0.3
    cg.addEllipse(in: CGRect(x: lensRect.midX - glint * 0.2, y: lensRect.midY + glint * 0.05, width: glint, height: glint))
    cg.setFillColor(NSColor(srgbRed: 0.45, green: 0.62, blue: 0.95, alpha: 0.7).cgColor)
    cg.fillPath()

    // Top highlight stroke
    cg.addPath(bodyPath)
    cg.setStrokeColor(NSColor.white.withAlphaComponent(0.12).cgColor)
    cg.setLineWidth(max(1, s * 0.004))
    cg.strokePath()
    cg.restoreGState()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])
}

for base in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = scale == 1 ? "icon_\(base)x\(base).png" : "icon_\(base)x\(base)@2x.png"
        if let data = render(size: base * scale) {
            try data.write(to: output.appendingPathComponent(name))
        }
    }
}
print("Icon set written to \(output.path)")
