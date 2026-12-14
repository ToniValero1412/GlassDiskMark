import AppKit

// Dibuja el icono de VeloDisk (un velocímetro) en todos los tamaños de un .iconset.
let outputDirectory = CommandLine.arguments[1]

func render(_ pixels: Int) -> Data {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
        samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
        bytesPerRow: 0, bitsPerPixel: 0
    )!
    rep.size = NSSize(width: 1024, height: 1024)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    let body = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 185, yRadius: 185)

    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.35)
    shadow.shadowBlurRadius = 28
    shadow.shadowOffset = NSSize(width: 0, height: -12)
    shadow.set()
    NSColor.black.setFill()
    body.fill()
    NSGraphicsContext.restoreGraphicsState()

    NSGradient(colors: [
        NSColor(srgbRed: 0.04, green: 0.10, blue: 0.21, alpha: 1),
        NSColor(srgbRed: 0.04, green: 0.40, blue: 0.46, alpha: 1),
    ])!.draw(in: body, angle: 65)

    let center = NSPoint(x: 512, y: 455)
    let radius: CGFloat = 275

    let track = NSBezierPath()
    track.appendArc(withCenter: center, radius: radius, startAngle: 215, endAngle: -35, clockwise: true)
    track.lineWidth = 58
    track.lineCapStyle = .round
    NSColor.white.withAlphaComponent(0.14).setStroke()
    track.stroke()

    let fill = NSBezierPath()
    fill.appendArc(withCenter: center, radius: radius, startAngle: 215, endAngle: 25, clockwise: true)
    fill.lineWidth = 58
    fill.lineCapStyle = .round
    NSColor(srgbRed: 0.36, green: 0.92, blue: 0.82, alpha: 1).setStroke()
    fill.stroke()

    let angle = 25 * CGFloat.pi / 180
    let needle = NSBezierPath()
    needle.move(to: center)
    needle.line(to: NSPoint(x: center.x + cos(angle) * 220, y: center.y + sin(angle) * 220))
    needle.lineWidth = 30
    needle.lineCapStyle = .round
    NSColor.white.setStroke()
    needle.stroke()

    NSColor.white.setFill()
    NSBezierPath(ovalIn: NSRect(x: center.x - 50, y: center.y - 50, width: 100, height: 100)).fill()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let sizes: [(Int, String)] = [
    (16, "16x16"), (32, "16x16@2x"), (32, "32x32"), (64, "32x32@2x"), (128, "128x128"),
    (256, "128x128@2x"), (256, "256x256"), (512, "256x256@2x"), (512, "512x512"), (1024, "512x512@2x"),
]
for (pixels, name) in sizes {
    try! render(pixels).write(to: URL(fileURLWithPath: "\(outputDirectory)/icon_\(name).png"))
}
