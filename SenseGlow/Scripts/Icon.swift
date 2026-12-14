import AppKit

// Run with swift Scripts/Icon.swift <output.iconset> before iconutil.
guard CommandLine.arguments.count == 2 else {
    FileHandle.standardError.write(Data("Usage: swift Scripts/Icon.swift <output.iconset>\n".utf8))
    exit(2)
}
let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

let space = CGColorSpace(name: CGColorSpace.sRGB)!
func color(_ hex: Int, _ opacity: CGFloat = 1) -> CGColor {
    let rgb = [16, 8, 0].map { CGFloat((hex >> $0) & 255) / 255 }
    return CGColor(colorSpace: space, components: rgb + [opacity])!
}

func render(_ size: Int) -> Data {
    let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
                            bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let scale = CGFloat(size) / 1024
    context.scaleBy(x: scale, y: scale)
    let plate = CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824),
                       cornerWidth: 189, cornerHeight: 189, transform: nil)
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -12 * scale), blur: 24 * scale, color: color(0x050618, 0.4))
    context.addPath(plate)
    context.setFillColor(color(0x080b1a))
    context.fillPath()
    context.restoreGState()
    context.addPath(plate)
    context.clip()
    func gradient(_ colors: [CGColor]) -> CGGradient {
        CGGradient(colorsSpace: space, colors: colors as CFArray, locations: nil)!
    }
    context.drawLinearGradient(gradient([color(0x212c49), color(0x11152c), color(0x070918)]),
                               start: CGPoint(x: 370, y: 924), end: CGPoint(x: 640, y: 100),
                               options: [.drawsAfterEndLocation, .drawsBeforeStartLocation])
    for (x, tint) in [(250, 0x00caff), (512, 0x826aff), (774, 0xff3588)] {
        let p = CGPoint(x: x, y: x == 512 ? 703 : 459)
        context.drawRadialGradient(gradient([color(tint, 0.28), color(tint, 0)]),
                                   startCenter: p, startRadius: 0, endCenter: p, endRadius: 360, options: [])
    }
    context.addPath(plate)
    context.setStrokeColor(color(0xe3ebff, 0.20))
    context.setLineWidth(9)
    context.strokePath()

    let strip = CGMutablePath()
    strip.move(to: CGPoint(x: 246, y: 315))
    strip.addLine(to: CGPoint(x: 246, y: 625))
    strip.addCurve(to: CGPoint(x: 336, y: 715), control1: CGPoint(x: 246, y: 681), control2: CGPoint(x: 280, y: 715))
    strip.addLine(to: CGPoint(x: 688, y: 715))
    strip.addCurve(to: CGPoint(x: 778, y: 625), control1: CGPoint(x: 744, y: 715), control2: CGPoint(x: 778, y: 681))
    strip.addLine(to: CGPoint(x: 778, y: 315))

    func band(_ width: CGFloat, _ ink: CGGradient, opacity: CGFloat = 1) {
        context.saveGState()
        context.setAlpha(opacity)
        context.addPath(strip.copy(strokingWithWidth: width, lineCap: .round, lineJoin: .round, miterLimit: 2))
        context.clip()
        context.drawLinearGradient(ink, start: CGPoint(x: 210, y: 512), end: CGPoint(x: 814, y: 512),
                                   options: [.drawsAfterEndLocation, .drawsBeforeStartLocation])
        context.restoreGState()
    }
    let neon = gradient([0x09f5ff, 0x368aff, 0x8d54ff, 0xe241ff, 0xff416e].map { color($0) })
    let center = gradient([0xaaffff, 0x90ccff, 0xd5beff, 0xffabfa, 0xffb4ce].map { color($0) })
    // Accumulate narrow translucent bands to keep the glow tinted along the entire bend.
    let thickness: CGFloat = size < 64 ? 88 : 74
    for i in (1...26).reversed() {
        let t = CGFloat(i) / 26
        band(thickness + t * 225, neon, opacity: 0.105 * (1 - t) * (1 - t))
    }
    band(thickness, neon)
    band(thickness * 0.70, center, opacity: 0.47)
    band(thickness * 0.40, center)
    return NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!
}

for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let suffix = scale == 1 ? "" : "@2x"
        let filename = "icon_\(points)x\(points)\(suffix).png"
        try render(points * scale).write(to: folder.appendingPathComponent(filename), options: .atomic)
    }
}
