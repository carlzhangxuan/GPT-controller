import XCTest
@testable import GlowCore

final class SyncBufferTests: XCTestCase {
    private func capture(_ feed: SyncBuffer, mirror: Bool = false) -> SyncBuffer.Snapshot {
        feed.snapshot(brightness: 0.22, hue: 0.53, sensitivity: 1, mirror: mirror)
    }

    func testScreenKeepsStaticColorsAndMirrorsInPhysicalOrder() {
        let feed = SyncBuffer(.screen)
        feed.accept(samples: [0.7, -0.7], rate: 48000)
        XCTAssertFalse(capture(feed).received)
        var pixels = StripFrame.off.pixels
        pixels[0] = Pixel(r: 255, g: 0, b: 0)
        pixels[53] = Pixel(r: 0, g: 0, b: 255)
        let frame = StripFrame(pixels: pixels)
        feed.accept(frame: frame)
        XCTAssertTrue(capture(feed).received)
        XCTAssertEqual(capture(feed).frame.pixels.first, Pixel(r: 56, g: 0, b: 0))
        XCTAssertEqual(capture(feed, mirror: true).frame.pixels.first, Pixel(r: 0, g: 0, b: 56))
        XCTAssertEqual(capture(feed).frame, frame.dimmed(to: 0.22))
        feed.clear()
        feed.accept(frame: frame)
        XCTAssertEqual(capture(feed).frame, .off)
    }

    func testSourceIsolationAndLateAudioAfterStop() {
        let audio: [Float] = (0..<1024).map { $0 % 2 == 0 ? 0.6 : -0.6 }
        for mode in [SyncBuffer.Source.mic, .output] {
            let feed = SyncBuffer(mode)
            feed.accept(frame: StripFrame.render(.init(), seconds: 2))
            XCTAssertFalse(capture(feed).received)
            feed.accept(samples: audio, rate: 48000)
            let result = capture(feed)
            XCTAssertGreaterThan(result.level, 0)
            XCTAssertNotEqual(result.frame, .off)
            XCTAssertTrue(result.frame.pixels.allSatisfy { max($0.r, $0.g, $0.b) <= 56 })
            feed.clear()
            feed.accept(samples: audio, rate: 48000)
            XCTAssertFalse(feed.open)
            XCTAssertFalse(capture(feed).received)
            XCTAssertEqual(capture(feed).frame, .off)
        }
    }

    func testAllLiveFramesObeyBrightnessLimit() throws {
        let frame = StripFrame(pixels: Array(repeating: Pixel(r: 255, g: 200, b: 80), count: 54))
        XCTAssertEqual(frame.dimmed(to: 1).pixels.first, Pixel(r: 128, g: 100, b: 40))
        XCTAssertEqual(frame.dimmed(to: .nan), .off)
        XCTAssertEqual(frame.dimmed(to: -.infinity), .off)
        XCTAssertEqual(frame.dimmed(to: -0.1), .off)
        XCTAssertEqual(frame.dimmed(to: 0.3).bytes.count, 168)
    }
}
