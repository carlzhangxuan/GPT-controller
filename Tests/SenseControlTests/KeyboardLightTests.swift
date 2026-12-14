import XCTest
@testable import SenseControl

@MainActor
final class KeyboardLightTests: XCTestCase {
    // KeyboardLight owns these counters on its serial queue. Inspect them only
    // after a synchronous release has drained all writes.
    private final class Wire: LampTransport {
        var opens = 0
        var frames = [[UInt8]]()
        var failNextUpdate = false
        private var lampID: UInt8 = 0

        func open() throws -> AzothLamp {
            opens += 1
            return try AzothLamp(self, wait: { _ in })
        }

        func read(_ id: UInt8, count: Int) throws -> [UInt8] {
            var reply = [UInt8](repeating: 0, count: count)
            reply[0] = id
            switch (id, count) {
            case (1, 23):
                reply[1] = 81
                reply[3] = 80
                reply[15] = 1
                reply[19] = 1
            case (3, 29):
                reply[1] = lampID
                reply[3] = lampID
                reply[23...27] = [255, 255, 255, 255, 1]
            default: throw LampFailure.read
            }
            return reply
        }

        func write(_ bytes: [UInt8]) throws {
            if bytes.first == 2 { lampID = bytes[1]; return }
            frames.append(bytes)
            if failNextUpdate && (bytes.first == 4 || bytes.first == 5) {
                failNextUpdate = false
                throw LampFailure.write
            }
        }

        var transfers: [[UInt8]] { frames.filter { $0.first == 6 } }
    }

    private let keyboard = DesktopHID(id: "usb:0b05:1b3f:00000001", name: "ROG AZOTH EXTREME",
        transport: "USB", isReceiver: false)
    private var connected: InputSnapshot { InputSnapshot(keyboards: [keyboard]) }

    private func store() throws -> UserDefaults {
        let suite = "KeyboardLightTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return defaults
    }

    private func eventually(file: StaticString = #filePath, line: UInt = #line,
        _ ready: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(2)
        while !ready() {
            guard ContinuousClock.now < deadline else { return XCTFail("Light did not settle", file: file, line: line) }
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    func testDefaultDeviceControlAndUnsupportedConnectionsNeverOpenLamp() throws {
        let wire = Wire()
        let light = KeyboardLight(defaults: try store(), open: wire.open)
        XCTAssertEqual(light.effect, .device)
        light.update(enabled: true, devices: connected)
        XCTAssertTrue(light.available)
        light.brightness = 0.3
        light.retry()
        light.update(enabled: false, devices: connected)
        light.effect = .solid
        light.test()
        XCTAssertFalse(light.testing)
        let wireless = DesktopHID(id: "bluetooth:0b05:1b3f:00000002", name: keyboard.name,
            transport: "Bluetooth", isReceiver: false)
        for devices in [InputSnapshot(), InputSnapshot(keyboards: [wireless]),
            InputSnapshot(keyboards: [keyboard, keyboard])] {
            light.update(enabled: true, devices: devices)
            XCTAssertFalse(light.available)
            light.test()
            XCTAssertFalse(light.testing)
        }
        light.stop()
        XCTAssertEqual(wire.opens, 0)
    }

    func testSolidEditsCoalesceAndOffRestoresOnceWithoutLosingSettings() async throws {
        let wire = Wire()
        let defaults = try store()
        let light = KeyboardLight(defaults: defaults, open: wire.open)
        defer { light.stop() }
        light.update(enabled: true, devices: connected)
        light.effect = .solid
        light.hue = 0
        light.brightness = 0.5
        let red = Array(repeating: LampRGB(128, 0, 0), count: 16)
        try await eventually { light.colors == red }
        light.update(enabled: false, devices: connected)
        light.stop()
        XCTAssertFalse(light.available)
        XCTAssertEqual(wire.transfers, [[6, 0], [6, 1]])
        XCTAssertEqual(wire.frames.filter { $0.first == 5 }.last, [5, 1, 0, 0, 80, 0, 128, 0, 0, 255])

        let next = KeyboardLight(defaults: defaults, open: wire.open)
        defer { next.stop() }
        XCTAssertEqual(next.effect, .solid)
        XCTAssertEqual(next.hue, 0)
        XCTAssertEqual(next.brightness, 0.5)
        next.update(enabled: true, devices: connected)
        try await eventually { next.colors == red }
        next.stop()
        next.stop()
        XCTAssertEqual(wire.opens, 2)
        XCTAssertEqual(wire.transfers, [[6, 0], [6, 1], [6, 0], [6, 1]])
    }

    func testTemporaryTestAnimatesAndReturnsToKeyboardWithoutPersisting() async throws {
        let wire = Wire()
        let defaults = try store()
        let light = KeyboardLight(defaults: defaults, open: wire.open)
        defer { light.stop() }
        light.update(enabled: true, devices: connected)
        let idle = light.colors
        light.test()
        XCTAssertTrue(light.testing)
        try await eventually { light.colors != idle }
        let first = light.colors
        try await eventually { light.colors != first }
        light.test()
        XCTAssertFalse(light.testing)
        XCTAssertEqual(light.colors, idle)
        XCTAssertEqual(wire.transfers, [[6, 0], [6, 1]])
        XCTAssertGreaterThanOrEqual(wire.frames.filter { $0[0] == 4 && $0[2] == 1 }.count, 2)
        XCTAssertEqual(KeyboardLight(defaults: defaults, open: wire.open).effect, .device)
    }

    func testDisconnectDiscardsPendingCompletionAndRestoresOnce() async throws {
        let wire = Wire()
        let light = KeyboardLight(defaults: try store(), open: wire.open)
        let idle = light.colors
        light.update(enabled: true, devices: connected)
        light.test()
        // While still on the main actor, drain the worker before its UI
        // callback can run. A stale result must not revive the test.
        light.update(enabled: true, devices: InputSnapshot())
        let disconnected = light.status
        await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
        XCTAssertFalse(light.available)
        XCTAssertFalse(light.testing)
        XCTAssertEqual(light.colors, idle)
        XCTAssertEqual(light.status, disconnected)
        XCTAssertNil(light.failure)
        light.stop()
        XCTAssertEqual(wire.transfers, [[6, 0], [6, 1]])
    }

    func testFailedFrameStopsTestAndRetryCanRecover() async throws {
        let wire = Wire()
        let light = KeyboardLight(defaults: try store(), open: wire.open)
        defer { light.stop() }
        light.effect = .solid
        light.update(enabled: true, devices: connected)
        let expected = KeyboardEffect.solid.colors(at: 0, hue: light.hue, brightness: light.brightness)
        try await eventually { light.colors == expected }
        let active = light.status
        wire.failNextUpdate = true
        light.test()
        try await eventually { light.failure == .write }
        XCTAssertFalse(light.testing)
        XCTAssertEqual(light.status, LampFailure.write.message)
        light.retry()
        try await eventually { light.status == active }
        XCTAssertEqual(light.colors, expected)
        XCTAssertNil(light.failure)
        light.stop()
        XCTAssertEqual(wire.transfers, [[6, 0], [6, 1], [6, 0], [6, 1]])
    }
}
