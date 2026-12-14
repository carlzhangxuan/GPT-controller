import XCTest
@testable import GlowCore

final class EdgeSamplingTests: XCTestCase {
    func testOrderAndPaddedRows() throws {
        // Two pixels per LED, each edge cell has a distinct red/green pair.
        // The unused row padding is bright white and must never be sampled.
        let width = 52, height = 28, stride = 240
        var data = [UInt8](repeating: 255, count: height * stride)
        func color(_ x: Int, _ y: Int) -> Pixel {
            Pixel(r: UInt8(7 * x), g: UInt8(11 * y), b: 37)
        }
        for y in 0..<height {
            for x in 0..<width {
                let offset = stride * y + 4 * x
                let pixel = color(x / 2, y / 2)
                data[offset] = pixel.b
                data[offset + 1] = pixel.g
                data[offset + 2] = pixel.r
            }
        }
        var sampler = EdgeSampler()
        let frame = try XCTUnwrap(data.withUnsafeBytes {
            sampler.sample(bgra: $0, width: width, height: height, bytesPerRow: stride)
        })
        let left = (0..<14).reversed().map { color(0, $0) }
        let top = (0..<26).map { color($0, 0) }
        let right = (0..<14).map { color(25, $0) }
        XCTAssertEqual(frame.pixels, left + top + right)
    }

    func testCenterContentDoesNotLeakIntoBlackEdges() {
        let width = 321, height = 181
        var data = [UInt8](repeating: 0, count: width * height * 4)
        for y in 20..<(height - 20) {
            for x in 20..<(width - 20) {
                data[(y * width + x) * 4 + 1] = 255
            }
        }
        var sampler = EdgeSampler()
        XCTAssertEqual(data.withUnsafeBytes {
            sampler.sample(bgra: $0, width: width, height: height, bytesPerRow: width * 4)
        }, .off)
    }

    func testSmallImageSmoothingBlackAndReset() throws {
        var sampler = EdgeSampler()
        func sample(_ bgra: [UInt8]) throws -> StripFrame {
            try XCTUnwrap(bgra.withUnsafeBytes {
                sampler.sample(bgra: $0, width: 1, height: 1, bytesPerRow: 4)
            })
        }
        let red: [UInt8] = [0, 0, 255, 255]
        let blue: [UInt8] = [255, 0, 0, 255]
        XCTAssertTrue(try sample(red).pixels.allSatisfy { $0 == Pixel(r: 255, g: 0, b: 0) })
        let transition = try sample(blue).pixels[0]
        XCTAssertTrue(transition.b > transition.r && transition.r > 0)
        sampler.reset()
        XCTAssertEqual(try sample(blue).pixels[0], Pixel(r: 0, g: 0, b: 255))
        XCTAssertEqual(try sample([4, 2, 1, 255]), .off)
    }

    func testRejectsInvalidBuffersWithoutOverflow() {
        var sampler = EdgeSampler()
        let data = [UInt8](repeating: 0, count: 15)
        data.withUnsafeBytes { buffer in
            for (w, h, stride) in [(0, 1, 4), (1, -1, 4), (1, 1, 0), (2, 1, 7),
                                   (2, 2, 8), (Int.max, 1, Int.max), (1, Int.max, 4)] {
                XCTAssertNil(sampler.sample(bgra: buffer, width: w, height: h, bytesPerRow: stride))
            }
        }
    }
}
