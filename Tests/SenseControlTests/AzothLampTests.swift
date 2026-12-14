import XCTest
@testable import SenseControl

final class AzothLampTests: XCTestCase {
    // Only this simulated lighting interface is used. Report IDs include the
    // first byte, and the 81 lamp IDs run right to left in this fixture.
    private final class Transport: LampTransport {
        var header: [UInt8] = [
            1, 81, 0, 0xe0, 0x93, 4, 0, 0, 0, 0, 0, 0, 0, 0, 0,
            1, 0, 0, 0, 0xa0, 0x86, 1, 0,  // keyboard, 100,000 microseconds
        ]
        var alterLamp: ((inout [UInt8]) -> Void)?
        var writes = [[UInt8]]()
        var failRead: UInt8?
        var failWrite: ([UInt8]) -> Bool = { _ in false }
        var frames: [[UInt8]] { writes.filter { $0.first != 2 } }

        func read(_ id: UInt8, count: Int) throws -> [UInt8] {
            if failRead == id { throw LampFailure.read }
            if id == 1 {
                XCTAssertEqual(count, 23)
                return header
            }
            guard id == 3, let request = writes.last, request.count == 3, request[0] == 2 else {
                XCTFail("Unexpected report request")
                throw LampFailure.read
            }
            XCTAssertEqual(count, 29)
            var lamp = [UInt8](repeating: 0, count: 29)
            lamp[0...2] = [3, request[1], 0]
            let x = (15 - Int(request[1]) % 16) * 18_000 + 10_000
            for i in 0..<4 { lamp[3 + i] = UInt8(truncatingIfNeeded: x >> (8 * i)) }
            lamp[23...27] = [255, 255, 255, 255, 1]
            alterLamp?(&lamp)
            return lamp
        }

        func write(_ bytes: [UInt8]) throws {
            writes.append(bytes)
            if failWrite(bytes) { throw LampFailure.write }
        }
    }

    private let solid = Array(repeating: LampRGB(31, 98, 201), count: 16)
    private let gradient = (UInt8(0)..<16).map { LampRGB($0, 100 + $0, 250 - $0) }

    func testInvalidArrayMetadataFailsBeforeAnyWrite() {
        for change: (inout [UInt8]) -> Void in [
            { $0 = [] }, { $0.removeLast() }, { $0.append(0) }, { $0[0] = 3 },
            { $0[1] = 80 }, { $0[2] = 1 }, { $0[15] = 2 }, { $0[18] = 1 },
            { $0[19...22] = [0, 0, 0, 0] }, { $0[19] += 1 },
        ] {
            let wire = Transport()
            change(&wire.header)
            XCTAssertThrowsError(try AzothLamp(wire)) { XCTAssertEqual($0 as? LampFailure, .unsupported) }
            XCTAssertTrue(wire.writes.isEmpty)
        }
    }

    func testInvalidLampMetadataNeverClaimsLights() {
        for change: (inout [UInt8]) -> Void in [
            { $0 = [] }, { $0.removeLast() }, { $0.append(0) }, { $0[0] = 2 },
            { if $0[1] == 80 { $0[1] = 79 } }, { $0[2] = 1 }, { $0[6] = 1 },
            { $0[23] = 0 }, { $0[26] = 1 }, { $0[27] = 0 }, { $0[3...6] = [0, 0, 0, 0] },
        ] {
            let wire = Transport()
            wire.alterLamp = change
            XCTAssertThrowsError(try AzothLamp(wire)) { XCTAssertEqual($0 as? LampFailure, .unsupported) }
            XCTAssertTrue(wire.frames.isEmpty)
        }
    }

    func testFailedDiscoveryUsesOnlyMetadataRequests() {
        for id: UInt8 in [1, 3] {
            let wire = Transport()
            wire.failRead = id
            XCTAssertThrowsError(try AzothLamp(wire)) { XCTAssertEqual($0 as? LampFailure, .read) }
            XCTAssertTrue(wire.frames.isEmpty)
        }
        let wire = Transport()
        wire.failWrite = { $0.first == 2 }
        XCTAssertThrowsError(try AzothLamp(wire)) { XCTAssertEqual($0 as? LampFailure, .write) }
        XCTAssertEqual(wire.writes, [[2, 0, 0]])
    }

    func testDiscoveryAndInvalidPalettesLeaveKeyboardInCharge() throws {
        let wire = Transport()
        let lamp = try AzothLamp(wire, wait: { _ in XCTFail("No update expected") })
        XCTAssertEqual(wire.writes, (UInt8(0)..<81).map { [2, $0, 0] })
        for length in [0, 15, 17] {
            XCTAssertThrowsError(try lamp.show(Array(repeating: LampRGB(0, 0, 0), count: length))) {
                XCTAssertEqual($0 as? LampFailure, .unsupported)
            }
        }
        try lamp.restore()
        XCTAssertTrue(wire.frames.isEmpty)
    }

    func testSolidUsesOneInclusiveRangeAndRestoresExactlyOnce() throws {
        let wire = Transport()
        do {
            let lamp = try AzothLamp(wire, wait: { _ in })
            try lamp.show(solid)
            try lamp.show(solid)
            try lamp.restore()
            try lamp.restore()
        }
        let range: [UInt8] = [5, 1, 0, 0, 80, 0, 31, 98, 201, 255]
        XCTAssertEqual(wire.frames, [[6, 0], range, range, [6, 1]])
    }

    func testGradientMapsPositionsAndCommitsOnlyTheFinalPartialPacket() throws {
        let wire = Transport()
        let lamp = try AzothLamp(wire, wait: { _ in })
        try lamp.show(gradient)
        try lamp.restore()
        let frames = wire.frames
        XCTAssertEqual(frames.first, [6, 0])
        XCTAssertEqual(frames.last, [6, 1])
        XCTAssertEqual(frames.count, 13)
        for (batch, packet) in frames.dropFirst().dropLast().enumerated() {
            guard packet.count == 51 else { return XCTFail("Expected 51 bytes") }
            let last = batch == 10
            XCTAssertEqual(packet[0...2], [4, last ? 1 : 8, last ? 1 : 0])
            for slot in 0..<8 {
                let id = batch * 8 + slot
                let identifier = 3 + 2 * slot
                let channel = 19 + 4 * slot
                let index = UInt8(15 - id % 16)
                XCTAssertEqual(packet[identifier...identifier + 1], [id <= 80 ? UInt8(id) : 0, 0])
                XCTAssertEqual(packet[channel...channel + 3],
                    id <= 80 ? [index, 100 + index, 250 - index, 255] : [0, 0, 0, 0])
            }
        }
    }

    func testMinimumIntervalAppliesAfterClaimAndBetweenFramesOnly() throws {
        let wire = Transport()
        var clock: TimeInterval = 0
        var delays = [TimeInterval]()
        let lamp = try AzothLamp(wire, now: { clock }, wait: { seconds in
            delays.append(seconds)
            clock += seconds
        })
        try lamp.show(gradient)
        XCTAssertEqual(delays, [0.1])
        clock += 0.025
        try lamp.show(solid)
        XCTAssertEqual(delays.count, 2)
        XCTAssertEqual(try XCTUnwrap(delays.last), 0.075, accuracy: 1e-9)
        clock += 0.2
        try lamp.show(gradient)
        XCTAssertEqual(delays.count, 2)
        try lamp.restore()
        try lamp.show(solid)
        XCTAssertEqual(delays.count, 3)
        XCTAssertEqual(try XCTUnwrap(delays.last), 0.1, accuracy: 1e-9)
    }

    func testFailedClaimOrUpdateRestoresAndAbortsIncompleteFrames() throws {
        for failingID: UInt8 in [4, 5, 6] {
            let wire = Transport()
            let lamp = try AzothLamp(wire, wait: { _ in })
            wire.failWrite = { bytes in
                guard bytes.first == failingID else { return false }
                if failingID == 4 { return bytes[3] == 8 }  // fail the second packet
                return bytes != [6, 1]
            }
            XCTAssertThrowsError(try lamp.show(failingID == 4 ? gradient : solid)) {
                XCTAssertEqual($0 as? LampFailure, .write)
            }
            try lamp.restore()
            XCTAssertEqual(wire.frames.first, [6, 0])
            XCTAssertEqual(wire.frames.last, [6, 1])
            XCTAssertEqual(wire.frames.filter { $0 == [6, 1] }.count, 1)
            XCTAssertFalse(wire.frames.contains { $0[0] == 4 && $0[2] == 1 })
        }
    }

    func testFailureToRestoreIsReportedAndCanBeRetried() throws {
        let wire = Transport()
        let lamp = try AzothLamp(wire, wait: { _ in })
        wire.failWrite = { $0.first == 5 || $0 == [6, 1] }
        XCTAssertThrowsError(try lamp.show(solid)) { XCTAssertEqual($0 as? LampFailure, .restore) }
        wire.failWrite = { _ in false }
        try lamp.restore()
        try lamp.restore()
        XCTAssertEqual(wire.frames.filter { $0 == [6, 1] }.count, 2)
    }

    func testDeinitReleasesAnActiveSession() throws {
        let wire = Transport()
        do {
            let lamp = try AzothLamp(wire, wait: { _ in })
            try lamp.show(solid)
        }
        XCTAssertEqual(wire.frames.last, [6, 1])
    }
}
