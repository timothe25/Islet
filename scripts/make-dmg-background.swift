// Renders the background of the installer disk image (1x and 2x).
// Usage: swift scripts/make-dmg-background.swift <output-folder>
import AppKit

let output = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ".")
try? FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

/// Window content size in points; icons sit at (170, 200) and (470, 200).
let size = CGSize(width: 640, height: 400)

func render(scale: CGFloat) -> Data? {
    let pixels = NSSize(width: size.width * scale, height: size.height * scale)
    guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(pixels.width), pixelsHigh: Int(pixels.height),
                                     bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                     colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
    rep.size = NSSize(width: size.width, height: size.height)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    // Soft blue gradient, matching the app icon.
    NSGradient(colors: [NSColor(srgbRed: 0.93, green: 0.95, blue: 0.99, alpha: 1),
                        NSColor(srgbRed: 0.82, green: 0.87, blue: 0.96, alpha: 1)])?
        .draw(in: NSRect(origin: .zero, size: size), angle: -90)

    // Title.
    let title = NSMutableParagraphStyle()
    title.alignment = .center
    ("Installer Islet" as NSString).draw(
        in: NSRect(x: 0, y: size.height - 78, width: size.width, height: 34),
        withAttributes: [.font: NSFont.systemFont(ofSize: 24, weight: .semibold),
                         .foregroundColor: NSColor(srgbRed: 0.1, green: 0.16, blue: 0.3, alpha: 1),
                         .paragraphStyle: title])

    // Arrow between the two icons (Finder's y axis is flipped: icons are at y = 200 from the top).
    let arrowY = size.height - 200
    let arrow = NSBezierPath()
    arrow.move(to: NSPoint(x: 262, y: arrowY))
    arrow.line(to: NSPoint(x: 370, y: arrowY))
    arrow.lineWidth = 5
    arrow.lineCapStyle = .round
    let tint = NSColor(srgbRed: 0.27, green: 0.47, blue: 0.75, alpha: 1)
    tint.setStroke()
    arrow.stroke()
    let head = NSBezierPath()
    head.move(to: NSPoint(x: 356, y: arrowY + 15))
    head.line(to: NSPoint(x: 378, y: arrowY))
    head.line(to: NSPoint(x: 356, y: arrowY - 15))
    head.lineWidth = 5
    head.lineCapStyle = .round
    head.lineJoinStyle = .round
    head.stroke()

    // Instructions.
    let body = NSMutableParagraphStyle()
    body.alignment = .center
    ("Glissez Islet dans le dossier Applications, puis ouvrez-le depuis Applications." as NSString).draw(
        in: NSRect(x: 40, y: 62, width: size.width - 80, height: 22),
        withAttributes: [.font: NSFont.systemFont(ofSize: 13, weight: .medium),
                         .foregroundColor: NSColor(srgbRed: 0.2, green: 0.26, blue: 0.4, alpha: 1),
                         .paragraphStyle: body])
    ("Premier lancement : Réglages Système › Confidentialité et sécurité › Ouvrir quand même." as NSString).draw(
        in: NSRect(x: 40, y: 38, width: size.width - 80, height: 20),
        withAttributes: [.font: NSFont.systemFont(ofSize: 11),
                         .foregroundColor: NSColor(srgbRed: 0.35, green: 0.4, blue: 0.52, alpha: 1),
                         .paragraphStyle: body])

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])
}

for (scale, name) in [(CGFloat(1), "background.png"), (2, "background@2x.png")] {
    if let data = render(scale: scale) {
        try data.write(to: output.appendingPathComponent(name))
    }
}
print("DMG background written to \(output.path)")
