// Draws the FileRouter app icon. Usage: swift scripts/make-icon.swift Support/AppIcon.iconset
import AppKit

let outDir = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "AppIcon.iconset")
try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

func render(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: px, height: px)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    defer { NSGraphicsContext.restoreGraphicsState() }

    let s = CGFloat(px)
    // macOS icon grid: the rounded square fills ~80% of the canvas.
    let body = NSRect(x: s * 0.1, y: s * 0.1, width: s * 0.8, height: s * 0.8)
    let radius = body.width * 0.225
    let shape = NSBezierPath(roundedRect: body, xRadius: radius, yRadius: radius)

    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.28)
    shadow.shadowBlurRadius = s * 0.025
    shadow.shadowOffset = NSSize(width: 0, height: -s * 0.012)
    shadow.set()
    NSColor.white.setFill()
    shape.fill()
    NSGraphicsContext.restoreGraphicsState()

    NSGradient(
        starting: NSColor(calibratedRed: 0.29, green: 0.62, blue: 1.00, alpha: 1),
        ending: NSColor(calibratedRed: 0.35, green: 0.30, blue: 0.92, alpha: 1)
    )!.draw(in: shape, angle: -90)

    // Soft highlight on the top half.
    NSGraphicsContext.saveGraphicsState()
    shape.addClip()
    NSGradient(
        starting: NSColor.white.withAlphaComponent(0.18), ending: NSColor.white.withAlphaComponent(0)
    )!.draw(in: NSRect(x: body.minX, y: body.midY, width: body.width, height: body.height / 2), angle: -90)
    NSGraphicsContext.restoreGraphicsState()

    // A document on the left, branching arrows on the right: "this file goes there".
    let config = NSImage.SymbolConfiguration(pointSize: body.width * 0.30, weight: .medium)
        .applying(NSImage.SymbolConfiguration(paletteColors: [.white]))
    func draw(_ name: String, centeredAt p: NSPoint, scale: CGFloat = 1, alpha: CGFloat = 1) {
        guard let sym = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(config)
        else { return }
        let size = NSSize(width: sym.size.width * scale, height: sym.size.height * scale)
        sym.draw(
            in: NSRect(x: p.x - size.width / 2, y: p.y - size.height / 2, width: size.width, height: size.height),
            from: .zero, operation: .sourceOver, fraction: alpha)
    }
    draw("doc.text.fill", centeredAt: NSPoint(x: body.minX + body.width * 0.31, y: body.midY), scale: 1.05)
    draw("arrow.triangle.branch", centeredAt: NSPoint(x: body.minX + body.width * 0.70, y: body.midY), scale: 1.0)

    return rep.representation(using: .png, properties: [:])!
}

let sizes: [(String, Int)] = [
    ("icon_16x16", 16), ("icon_16x16@2x", 32), ("icon_32x32", 32), ("icon_32x32@2x", 64),
    ("icon_128x128", 128), ("icon_128x128@2x", 256), ("icon_256x256", 256), ("icon_256x256@2x", 512),
    ("icon_512x512", 512), ("icon_512x512@2x", 1024),
]
for (name, px) in sizes {
    try render(px).write(to: outDir.appending(path: "\(name).png"))
}
print("wrote \(outDir.path)")
