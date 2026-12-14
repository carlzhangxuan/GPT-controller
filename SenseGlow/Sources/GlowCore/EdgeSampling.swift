/// Converts an upright, top-left-origin BGRA display image into strip order.
/// The caller owns the image for the duration of sample(). Only LED colors persist.
public struct EdgeSampler {
    private var previous: [Pixel]?

    public init() {}

    public mutating func reset() { previous = nil }

    public mutating func sample(bgra: UnsafeRawBufferPointer, width: Int, height: Int,
                                bytesPerRow: Int) -> StripFrame? {
        // Validate before multiplying dimensions or indexing a padded scanline.
        guard width > 0, height > 0, bytesPerRow > 0,
              width <= Int.max / StripFrame.top, height <= Int.max / StripFrame.top,
              width <= bytesPerRow / 4, width <= bgra.count / 4,
              height - 1 <= (bgra.count - 4 * width) / bytesPerRow,
              bgra.baseAddress != nil else { return nil }

        // One LED pitch into the picture. A bounded grid keeps work independent
        // of display resolution, including on a full-size Retina frame.
        let sideDepth = max(1, width / StripFrame.top)
        let topDepth = max(1, height / StripFrame.sides)
        var colors = [Pixel]()
        colors.reserveCapacity(StripFrame.count)

        func appendRegion(x: Int, y: Int, w: Int, h: Int) {
            let nx = min(8, w), ny = min(8, h)
            let count = nx * ny
            var r = 0, g = 0, b = 0
            for j in 0..<ny {
                let row = (y + (2 * j + 1) * h / (2 * ny)) * bytesPerRow
                for i in 0..<nx {
                    let offset = row + (x + (2 * i + 1) * w / (2 * nx)) * 4
                    b += Int(bgra[offset])
                    g += Int(bgra[offset + 1])
                    r += Int(bgra[offset + 2])
                }
            }

            // Avoid residual light in black bars and when playback fades out.
            guard max(r, g, b) > 5 * count else {
                colors.append(.black)
                return
            }
            let old = previous?[colors.count]
            func channel(_ total: Int, _ last: UInt8?) -> UInt8 {
                let value = (total + count / 2) / count
                guard let last else { return UInt8(value) }
                return UInt8((3 * value + Int(last) + 2) / 4)
            }
            colors.append(Pixel(r: channel(r, old?.r), g: channel(g, old?.g), b: channel(b, old?.b)))
        }

        func side(_ x: Int, _ index: Int) {
            let y = index * height / StripFrame.sides
            let end = (index + 1) * height / StripFrame.sides
            appendRegion(x: x, y: y, w: sideDepth, h: max(1, end - y))
        }
        for i in (0..<StripFrame.sides).reversed() { side(0, i) }
        for i in 0..<StripFrame.top {
            let x = i * width / StripFrame.top
            let end = (i + 1) * width / StripFrame.top
            appendRegion(x: x, y: 0, w: max(1, end - x), h: topDepth)
        }
        for i in 0..<StripFrame.sides { side(width - sideDepth, i) }

        previous = colors
        return StripFrame(pixels: colors)
    }
}
