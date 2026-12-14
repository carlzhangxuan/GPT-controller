import XCTest
@testable import SenseControl

final class MasterButtonsTests: XCTestCase {
    private func slot(_ id: String = "usb:046d:c548:00000001:2", _ name: String = "MX Master 4",
        _ link: String = "Logi Bolt") -> MasterSlot? {
        MasterSlot(DesktopHID(id: id, name: name, transport: link, isReceiver: false))
    }

    func testOnlyExactBoltSlotAndMouse() {
        XCTAssertEqual(slot()?.slot, 2)
        XCTAssertEqual(slot()?.location, 1)
        for id in ["usb:046d:c548:00000000:2", "usb:046d:c548:00000001:7", "usb:046d:c548:00000001",
            "usb:046d:c547:00000001:1", "usb:046d:c548:00000001:0"] { XCTAssertNil(slot(id)) }
        XCTAssertNil(slot("usb:046d:c548:00000001:2", "MX Master 3S"))
        XCTAssertNil(slot("usb:046d:c548:00000001:2", "MX Master 4", "Bluetooth"))
    }

    private final class Simulation {
        var name = "MX Master 4"
        var ids: [[UInt8]] = [[0, 1], [1, 0xA0], [0, 0xC3]]
        var capable: UInt8 = 0x31
        var hapticTask: [UInt8] = [1, 9]
        var mode: [UInt8: UInt8] = [:]
        var high: UInt8 = 0
        var remap: [UInt8] = [0, 0]
        var feature: UInt8 = 9
        var writes: [[UInt8]] = []
        var commands = 0
        var dropWriteReply = false

        func query(_ index: UInt8, _ function: UInt8, _ data: [UInt8]) -> [UInt8]? {
            commands += 1
            switch (index, function) {
            case (0, 0):
                if data == [0, 5, 0] { return [7, 0, 0] }
                XCTAssertEqual(data, [0x1B, 4])
                return [feature, 0, 0]
            case (7, 0): return [UInt8(name.utf8.count), 0, 0]
            case (7, 0x20): return [3, 0, 0]
            case (7, 0x10): return Array((Array(name.utf8) + [UInt8](repeating: 0, count: 16)).prefix(16))
            case (9, 0): return [UInt8(ids.count), 0, 0]
            case (9, 0x10):
                let cid = ids[Int(data[0])]
                let task: [UInt8] = switch cid[1] {
                case 0x53: [0, 0x3C]
                case 0x56: [0, 0x3E]
                case 0xA0: hapticTask
                default: [0, 0x9C]
                }
                return cid + task + [capable, 0, 0, 0, 0]
            case (9, 0x20): return data + [mode[data[1]] ?? 0] + remap + [high]
            case (9, 0x30):
                XCTAssertEqual(data.count, 5)
                XCTAssertTrue(data[2] == 2 || data[2] == 3)
                XCTAssertEqual(data.suffix(2), [0, 0])
                writes.append(data)
                mode[data[1]] = data[2] & 1
                return dropWriteReply ? nil : data
            default: XCTFail("Unexpected HID++ operation"); return nil
            }
        }
    }

    func testNoAssignmentsOrCanceledDoesNotQuery() throws {
        let mouse = Simulation()
        let lease = MasterDiversion(try XCTUnwrap(slot()), query: mouse.query)
        lease.acquire([]) { true }
        lease.acquire([0, 1, 2]) { true }
        lease.acquire([5, 6]) { false }
        lease.restore()
        XCTAssertEqual(mouse.commands, 0)
    }

    func testRefuseForeignSlotDuplicateNondivertableRemappedOrBusyControls() throws {
        for setting in 0...7 {
            let mouse = Simulation()
            switch setting {
            case 0: mouse.name = "MX Master 3"
            case 1: mouse.ids.append([1, 0xA0])
            case 2: mouse.capable = 0x40
            case 3: mouse.remap = [0, 4]
            case 4: mouse.mode[0xA0] = 1
            case 5: mouse.mode[0xA0] = 4
            case 6: mouse.mode[0xA0] = 0x10
            default: mouse.hapticTask = [0, 0x9C]
            }
            let lease = MasterDiversion(try XCTUnwrap(slot()), query: mouse.query)
            lease.acquire([5]) { true }
            lease.restore()
            XCTAssertTrue(lease.owned.isEmpty)
            XCTAssertTrue(mouse.writes.isEmpty)
        }
    }

    func testReadbackEvenWithLostReplyAndReturnOnlyAcquiredControls() throws {
        let mouse = Simulation()
        mouse.mode[0xC3] = 1
        mouse.dropWriteReply = true
        let lease = MasterDiversion(try XCTUnwrap(slot()), query: mouse.query)
        lease.acquire([5, 6]) { true }
        XCTAssertTrue(lease.verified())
        XCTAssertEqual(lease.owned, [5])
        lease.restore()
        lease.restore()
        XCTAssertEqual(mouse.writes, [[1, 0xA0, 3, 0, 0], [1, 0xA0, 2, 0, 0]])
        XCTAssertTrue(lease.owned.isEmpty)
        XCTAssertEqual(mouse.mode[0xC3], 1)
    }

    func testNeverRestoreOverChangedDeviceFeatureOrReportingMode() throws {
        for change in 0...2 {
            let mouse = Simulation()
            let lease = MasterDiversion(try XCTUnwrap(slot()), query: mouse.query)
            lease.acquire([6]) { true }
            switch change {
            case 0: mouse.name = "Other"
            case 1: mouse.feature = 11
            default: mouse.mode[0xC3] = 5
            }
            XCTAssertFalse(lease.verified())
            lease.restore()
            XCTAssertEqual(mouse.writes, [[0, 0xC3, 3, 0, 0]])
        }
    }

    func testExistingMXMaster4BoltReportingNeedsNoWriteOnEntryOrExit() throws {
        let mouse = Simulation()
        mouse.ids += [[0, 0x53], [0, 0x56]]
        mouse.mode = [0x53: 1, 0x56: 17, 0xA0: 1, 0xC3: 1]
        mouse.high = 1
        let lease = MasterDiversion(try XCTUnwrap(slot()), query: mouse.query)
        lease.acquire([3, 4, 5, 6]) { true }
        XCTAssertTrue(lease.verified())
        XCTAssertEqual(lease.listening, [3, 4, 5, 6])
        XCTAssertTrue(lease.owned.isEmpty)
        let event: [UInt8] = [0x11, 2, 9, 0, 0, 0x56] + Array(repeating: 0, count: 14)
        var received = [Int]()
        event.withUnsafeBufferPointer { buffer in
            lease.notification(buffer) { if $1 { received.append($0) } }
        }
        XCTAssertEqual(received, [4])
        mouse.mode[0x53] = 0
        XCTAssertFalse(lease.verified())
        lease.restore()
        XCTAssertTrue(mouse.writes.isEmpty)
    }

    func testNativeSideButtonsAreNeverReprogrammed() throws {
        let mouse = Simulation()
        mouse.ids = [[0, 0x53], [0, 0x56]]
        let lease = MasterDiversion(try XCTUnwrap(slot()), query: mouse.query)
        lease.acquire([3, 4]) { true }
        XCTAssertTrue(lease.listening.isEmpty)
        XCTAssertTrue(mouse.writes.isEmpty)
    }

    func testSnapshotDiffSuppressesRepeatsOtherSlotsAndRawMotion() throws {
        let mouse = Simulation()
        let lease = MasterDiversion(try XCTUnwrap(slot()), query: mouse.query)
        lease.acquire([5, 6]) { true }
        var events: [Int] = []
        func send(_ data: [UInt8], slot: UInt8 = 2, function: UInt8 = 0, feature: UInt8 = 9) {
            let report = [0x11, slot, feature, function] + data + Array(repeating: UInt8(0), count: 16 - data.count)
            report.withUnsafeBufferPointer { buffer in
                lease.notification(buffer) { events.append($1 ? $0 : -$0) }
            }
        }
        send([1, 0xA0])
        send([1, 0xA0])
        send([], slot: 3)
        send([], function: 0x10)
        send([], feature: 10)
        send([0, 0xC3, 1, 0xA0])
        send([0, 0xC3])
        send([])
        XCTAssertEqual(events, [5, 6, -5, -6])
    }
}
