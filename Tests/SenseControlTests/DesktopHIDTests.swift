import XCTest

@testable import SenseControl

final class DesktopHIDTests: XCTestCase {
    private func endpoint(
        _ name: String, _ usage: Int, location: Int = 0, maker: String = "", transport: String = "USB",
        page: Int = 1, builtIn: Bool = false
    ) -> DesktopHID.Endpoint? {
        let metadata: [String: Any] = [
            "PrimaryUsagePage": page, "PrimaryUsage": usage, "Product": name,
            "Manufacturer": maker, "Transport": transport, "Built-In": builtIn,
            "VendorID": 0x046D, "ProductID": 0xC548, "LocationID": location,
        ]
        return DesktopHID.Endpoint { metadata[$0] }
    }

    func testReceiversRemainUnconfirmedAndNeverCreateKeyboards() {
        let devices = DesktopHID.classify([
            endpoint("USB Receiver", 6, location: 0x02140000, maker: "Logitech"),
            endpoint("USB Receiver", 2, location: 0x02140000, maker: "Logitech"),
            endpoint("USB Receiver", 2, location: 0x01133100, maker: "Logitech"),
            endpoint("ROG OMNI RECEIVER", 2, location: 0x02120000),
        ].compactMap { $0 })
        XCTAssertTrue(devices.keyboards.isEmpty)
        XCTAssertEqual(devices.mice.count, 3)
        XCTAssertTrue(devices.mice.allSatisfy(\.isReceiver))
        XCTAssertEqual(devices.mice.first?.id, "usb:046d:c548:01133100")
        XCTAssertEqual(devices.mice.first?.name, "Logitech USB Receiver")
        XCTAssertTrue(DesktopHID.classify([]).mice.isEmpty)
    }

    func testKeyboardAndMouseCompositeInterfacesAppearOnce() {
        let devices = DesktopHID.classify([
            endpoint("ROG AZOTH EXTREME", 6, location: 1),
            endpoint("ROG AZOTH EXTREME", 6, location: 1),
            endpoint("ROG AZOTH EXTREME", 2, location: 1),
            endpoint("Gaming Mouse", 2, location: 2),
            endpoint("Gaming Mouse", 6, location: 2),
            endpoint("Gaming Mouse", 6, location: 3),
        ].compactMap { $0 })
        XCTAssertEqual(devices.keyboards.map(\.name), ["ROG AZOTH EXTREME"])
        XCTAssertEqual(devices.mice.map(\.name), ["Gaming Mouse"])
    }

    func testPhysicalDevicesBeforeReceiversAndBuiltInKeyboard() {
        let devices = DesktopHID.classify([
            endpoint("Apple Internal Keyboard / Trackpad", 6, transport: "SPI", builtIn: true),
            endpoint("Apple Internal Keyboard / Trackpad", 2, transport: "SPI", builtIn: true),
            endpoint("Keyboard", 6, transport: "Bluetooth"),
            endpoint("USB Receiver", 2),
            endpoint("Mouse", 2, transport: "Bluetooth Low Energy"),
        ].compactMap { $0 })
        XCTAssertEqual(devices.keyboards.map(\.transport), ["Bluetooth", "Built-in"])
        XCTAssertEqual(devices.mice.map(\.transport), ["Bluetooth", "USB"])
        XCTAssertEqual(devices.mice.map(\.isReceiver), [false, true])
    }

    func testSkipsVirtualBridgeAndNonDesktopInterfaces() {
        XCTAssertNil(endpoint("Karabiner DriverKit VirtualHIDKeyboard", 6))
        XCTAssertNil(endpoint("Keyboard", 6, transport: "Virtual"))
        XCTAssertNil(endpoint("Hid Device", 6, maker: "Bridgesil"))
        XCTAssertNil(endpoint("Magic Trackpad", 2, transport: "Bluetooth"))
        XCTAssertNil(endpoint("Keyboard", 6, page: 12))
        XCTAssertNil(endpoint("DualSense", 5))
    }
}

final class BoltDeviceTests: XCTestCase {
    private func metadata(_ type: UInt8, name: String) -> (kind: BoltDevice.Kind, name: String)? {
        let bytes = Array(name.utf8)
        return BoltDevice.metadata(slot: 3) { request in
            XCTAssertEqual(request.count, 7)
            XCTAssertEqual(request.prefix(2), [0x10, 3])
            switch Array(request.dropFirst(2)) {
            case [0, 0x0C, 0, 5, 0]: return [0x10, 3, 0, 0x0C, 7, 0, 0]
            case [7, 0x2C, 0, 0, 0]: return [0x10, 3, 7, 0x2C, type, 0, 0]
            case [7, 0x0C, 0, 0, 0]: return [0x10, 3, 7, 0x0C, UInt8(bytes.count), 0, 0]
            default:
                XCTAssertEqual(request[2], 7)
                XCTAssertEqual(request[3], 0x1C)
                XCTAssertEqual(request.suffix(2), [0, 0])
                let part = bytes.dropFirst(Int(request[4])).prefix(16)
                return [0x11, 3, 7, 0x1C] + part + Array(repeating: 0, count: 16 - part.count)
            }
        }
    }

    func testMetadataUsesOnlyNameAndTypeGetsAndHandlesFragments() {
        XCTAssertEqual(metadata(3, name: "MX Master 4")?.kind, .mouse)
        XCTAssertEqual(metadata(5, name: "MX Ergo S")?.kind, .trackball)
        let keyboard = metadata(0, name: "Wireless Keyboard 日本語")
        XCTAssertEqual(keyboard?.kind, .keyboard)
        XCTAssertEqual(keyboard?.name, "Wireless Keyboard 日本語")
        XCTAssertNil(metadata(4, name: "Touchpad"))
        XCTAssertNil(metadata(3, name: ""))
        XCTAssertNil(metadata(3, name: "Unsafe\nname"))
        XCTAssertNil(metadata(3, name: String(repeating: "a", count: 65)))
    }

    func testIgnoresOtherClientsEventsSlotsAndInvalidHeaders() {
        let request: [UInt8] = [0x10, 3, 0, 0x0C, 0, 5, 0]
        func accepts(_ response: [UInt8]) -> Bool {
            response.withUnsafeBufferPointer { BoltDevice.matches($0, request) }
        }
        XCTAssertTrue(accepts([0x10, 3, 0, 0x0C, 7, 0, 0]))
        XCTAssertFalse(accepts([0x10, 3, 0, 0x0D, 7, 0, 0]))
        XCTAssertFalse(accepts([0x10, 3, 0, 0, 7, 0, 0]))
        XCTAssertFalse(accepts([0x10, 4, 0, 0x0C, 7, 0, 0]))
        XCTAssertFalse(accepts([0x10, 3, 0x8F, 0, 0x0D, 4, 0]))
        XCTAssertFalse(accepts([0x11, 3, 0, 0x0C, 7, 0, 0]))
        XCTAssertFalse(accepts([]))
    }

    func testNoAnswerOrUnoccupiedSlotCannotPresentADevice() {
        XCTAssertNil(BoltDevice.metadata(slot: 0) { _ in XCTFail("Invalid slot"); return nil })
        XCTAssertNil(BoltDevice.metadata(slot: 7) { _ in XCTFail("Invalid slot"); return nil })
        XCTAssertNil(BoltDevice.metadata(slot: 3) { _ in nil })
        XCTAssertNil(BoltDevice.metadata(slot: 3) { _ in [0x10, 3, 0x8F, 0, 0x0C, 4, 0] })
        XCTAssertNil(BoltDevice.metadata(slot: 3) { _ in [0x10, 3, 0, 0x0C, 0, 0, 0] })
        XCTAssertNil(BoltDevice.metadata(slot: 3) { _ in [0x10, 3, 0, 0x0C, 0x80, 0, 0] })
    }

    func testQuickRecheckIsBoundToSpecificPortsAndSlots() {
        let id = "usb:046d:c548:01133100"
        let mice = [3, 4].map { DesktopHID(id: "\(id):\($0)", name: "Mouse", transport: "Logi Bolt", isReceiver: false) }
        XCTAssertEqual(BoltDevice.slots(for: id, recheck: mice), [3, 4])
        XCTAssertEqual(BoltDevice.slots(for: "usb:046d:c548:02140000", recheck: mice), [])
        XCTAssertEqual(BoltDevice.slots(for: id, recheck: nil), [1, 2, 3, 4, 5, 6])
        XCTAssertEqual(BoltDevice.slots(for: id, recheck: []), [])
    }
}
