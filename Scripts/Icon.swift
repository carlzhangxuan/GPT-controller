import AppKit

// Draw the app icon at every macOS icon size. No external assets are needed.
for base in [16, 32, 128, 256, 512] {
    for resolution in [1, 2] {
        let width = base * resolution
        let image = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: width, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0)!
        let context = NSGraphicsContext(bitmapImageRep: image)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.cgContext.scaleBy(x: CGFloat(width) / 1024, y: CGFloat(width) / 1024)
        let tile = NSBezierPath(
            roundedRect: NSRect(x: 92, y: 92, width: 840, height: 840), xRadius: 192, yRadius: 192)
        let blue = NSColor.controlAccentColor
        let violet = blue.blended(withFraction: 0.28, of: .white) ?? blue
        NSGradient(starting: blue, ending: violet)!.draw(in: tile, angle: 75)
        let bubble = NSBezierPath(
            roundedRect: NSRect(x: 200, y: 319, width: 624, height: 429), xRadius: 163, yRadius: 163)
        NSColor.white.setFill()
        bubble.fill()
        let tail = NSBezierPath()
        tail.move(to: NSPoint(x: 347, y: 366))
        tail.line(to: NSPoint(x: 315, y: 223))
        tail.line(to: NSPoint(x: 510, y: 350))
        tail.fill()
        blue.setFill()
        for (i, h) in [80, 160, 276, 125, 210, 116, 66].enumerated() {
            NSBezierPath(
                roundedRect: NSRect(x: 296 + 65 * i, y: 531 - h / 2, width: 41, height: h), xRadius: 20,
                yRadius: 20
            ).fill()
        }
        NSGraphicsContext.restoreGraphicsState()
        let name = "icon_\(base)x\(base)" + (resolution == 1 ? "" : "@2x") + ".png"
        let path = URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent(name)
        try image.representation(using: .png, properties: [:])!.write(to: path)
    }
}
