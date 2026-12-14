import XCTest
@testable import GlowCore

final class AudioLightsTests: XCTestCase {
    private func tone(_ frequency: Double = 440, amplitude: Double = 0.1, rate: Double = 48_000) -> [Float] {
        (0..<2048).map { Float(amplitude * sin(2 * .pi * frequency * Double($0) / rate)) }
    }

    private func peak(_ pixel: Pixel) -> UInt8 { max(pixel.r, pixel.g, pixel.b) }

    func testQuietInputAndInvalidSamplesStayDark() {
        var lights = AudioLights()
        for samples: [Float] in [[], [0, 0, 0], [.nan, -.infinity, .infinity], tone(amplitude: 0.0001)] {
            lights.analyze(samples: samples, sampleRate: 48_000)
            XCTAssertEqual(lights.render(hue: .nan, sensitivity: 3), .off)
            XCTAssertEqual(lights.level, 0)
        }
        lights.analyze(samples: tone(), sampleRate: .nan)
        lights.analyze(samples: tone(), sampleRate: 0)
        XCTAssertEqual(lights.render(hue: 0.1, sensitivity: 1), .off)
    }

    func testMirroredBassAndTrebleIlluminateDifferentAreas() {
        for rate in [44_100.0, 48_000.0] {
            for frequency in [95.0, 7_000.0] {
                var lights = AudioLights()
                var frame = StripFrame.off
                let samples = tone(frequency, rate: rate)
                for _ in 0..<12 {
                    lights.analyze(samples: samples, sampleRate: rate)
                    frame = lights.render(hue: 0.33, sensitivity: 1)
                }
                XCTAssertTrue((0...1).contains(lights.level))
                XCTAssertEqual(frame.pixels, Array(frame.pixels.reversed()))
                let center = peak(frame.pixels[StripFrame.count / 2])
                let side = peak(frame.pixels[0])
                if frequency < 180 { XCTAssertGreaterThan(center, side) }
                else { XCTAssertGreaterThan(side, center) }
            }
        }
    }

    func testChunkBoundariesAndSensitivity() {
        var split = AudioLights(), whole = AudioLights()
        let samples = tone(amplitude: 0.02)
        whole.analyze(samples: samples, sampleRate: 48_000)
        for offset in stride(from: 0, to: samples.count, by: 256) {
            split.analyze(samples: Array(samples[offset..<(offset + 256)]), sampleRate: 48_000)
        }
        var stronger = whole
        let frame = whole.render(hue: 0.8, sensitivity: 1)
        XCTAssertEqual(frame, split.render(hue: 0.8, sensitivity: 1))
        XCTAssertNotEqual(frame, .off)
        let loud = stronger.render(hue: 0.8, sensitivity: 3)
        XCTAssertGreaterThan(stronger.level, whole.level)
        XCTAssertGreaterThan(loud.pixels.map(peak).max()!, frame.pixels.map(peak).max()!)
    }

    func testDecayWithoutCallbacksAndReset() {
        var lights = AudioLights()
        lights.analyze(samples: tone(), sampleRate: 48_000)
        _ = lights.render(hue: 0, sensitivity: 1)
        let initial = lights.level
        var reset = lights
        reset.reset()
        XCTAssertEqual(reset.level, 0)
        XCTAssertEqual(reset.render(hue: 0, sensitivity: 1), .off)
        XCTAssertNotEqual(lights.render(hue: 0, sensitivity: 1), .off)
        XCTAssertLessThan(lights.level, initial)
        for _ in 0..<24 { _ = lights.render(hue: 0, sensitivity: 1) }
        XCTAssertEqual(lights.level, 0)
        XCTAssertEqual(lights.render(hue: 0, sensitivity: 1), .off)
    }
}
