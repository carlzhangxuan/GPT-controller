import XCTest
@testable import GlowCore

final class GlowTests: XCTestCase {
    func testDiscoveryDoesNotSelectOtherUSBOrBluetoothDevices() {
        func accepts(_ path: String, _ vendor: Int = 0x1A86, _ product: Int = 0x7523, _ name: String = "USB Serial") -> Bool {
            StripDevice(path: path, registryID: 77, vendor: vendor, product: product, name: name) != nil
        }
        let path = "/dev/cu.usbserial-ABCD"
        XCTAssertTrue(accepts(path))
        XCTAssertFalse(accepts(path, 0x1234))
        XCTAssertFalse(accepts(path, 0x1A86, 0x55D4))
        XCTAssertFalse(accepts(path, 0x1A86, 0x7523, "USB Modem"))
        for other in ["/dev/tty.usbserial-ABCD","/dev/cu.Bluetooth-Incoming-Port","/dev/cu.usbserial-","/dev/cu.usbserial-1/../2"] {
            XCTAssertFalse(accepts(other))
        }
    }

    func testSK0124HeaderAndOff() {
        let bytes = StripFrame.off.bytes
        XCTAssertEqual(bytes.count, 168)
        XCTAssertEqual(Array(bytes.prefix(6)), [65, 100, 97, 0, 0, 54])
        XCTAssertTrue(bytes.dropFirst(6).allSatisfy { $0 == 0 })
    }

    func testTestPatternIsDimTimedAndUniform() throws {
        for index in 0...2 {
            let frame = try XCTUnwrap(StripFrame.test(at: 4 * Double(index)))
            var rgb = [UInt8](repeating: 0, count: 3)
            rgb[index] = 41
            XCTAssertEqual(Array(frame.bytes.dropFirst(6)), Array(repeating: rgb, count: 54).flatMap { $0 })
        }
        XCTAssertNil(StripFrame.test(at: -1))
        XCTAssertNil(StripFrame.test(at: 12))
        XCTAssertNil(StripFrame.test(at: .nan))
    }

    func testAnimationsAndColorLimits() {
        var settings = GlowSettings()
        for effect in Effect.allCases {
            settings.effect = effect
            for time in [-3.5, 0, 0.5, 4, 50, .infinity, .nan] as [Double] {
                let pixels = StripFrame.render(settings, seconds: time).pixels
                XCTAssertEqual(pixels.count,54)
                XCTAssertTrue(pixels.allSatisfy { max($0.r, $0.g, $0.b) <= 57 })
            }
            XCTAssertEqual(StripFrame.render(settings, seconds: 0) == StripFrame.render(settings, seconds: 2), effect == .solid)
        }
    }

    func testInvalidPreferencesAreBounded() throws {
        var s = GlowSettings()
        s.speed = 0
        s.brightness = 1
        s.hue = .nan
        let safe = s.sanitized()
        XCTAssertEqual(safe.speed,0.25)
        XCTAssertEqual(safe.brightness,0.50)
        XCTAssertEqual(safe.hue,0.53)
        let json = try JSONEncoder().encode(safe)
        XCTAssertEqual(try JSONDecoder().decode(GlowSettings.self, from: json), safe)
    }
}
