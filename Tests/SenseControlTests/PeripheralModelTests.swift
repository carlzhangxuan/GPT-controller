import XCTest

@testable import SenseControl

final class PeripheralModelTests: XCTestCase {
    private let azoth = DesktopHID(id: "usb:0b05:0000:00000001", name: "ROG AZOTH EXTREME",
        transport: "USB", isReceiver: false)
    private let master = DesktopHID(id: "usb:046d:c548:00000002:1", name: "MX Master 4",
        transport: "Logi Bolt", isReceiver: false)

    func testCurrentUSBAndBoltProductsSelectTheirOwnArtwork() {
        XCTAssertEqual(PeripheralModel.match(azoth, kind: .keyboard), .azothExtreme)
        XCTAssertEqual(PeripheralModel.match(master, kind: .mouse), .mxMaster4)
        XCTAssertEqual(PeripheralModel.azothExtreme.vendorAppName, "Armoury Crate Gear")
        XCTAssertEqual(PeripheralModel.mxMaster4.vendorAppName, "Logi Options+")
        XCTAssertNil(PeripheralModel.match(azoth, kind: .mouse))
        XCTAssertNil(PeripheralModel.match(master, kind: .keyboard))
        XCTAssertNil(PeripheralModel.match(master, kind: .camera))
    }

    func testBluetoothAllowsCaseSpacingAndMissingVIDButNotConflictingVendors() {
        func bluetooth(_ vendor: String, _ name: String, _ kind: InputKind) -> PeripheralModel? {
            .match(DesktopHID(id: "bluetooth:\(vendor):0000:00000000:\(name)", name: name,
                transport: "Bluetooth", isReceiver: false), kind: kind)
        }
        XCTAssertEqual(bluetooth("0000", "  ASUS ROG   AZOTH EXTREME ", .keyboard), .azothExtreme)
        XCTAssertEqual(bluetooth("046D", " Logitech MX MASTER 4 ", .mouse), .mxMaster4)
        XCTAssertEqual(bluetooth("0000", "MX Master 4 for Mac", .mouse), .mxMaster4)
        XCTAssertNil(bluetooth("0b05", "MX Master 4", .mouse))
        XCTAssertNil(bluetooth("046d", "ROG AZOTH EXTREME", .keyboard))
        XCTAssertNil(bluetooth("xxxx", "MX Master 4", .mouse))
    }

    func testOtherModelsAndReceiversCannotSelectArtwork() {
        for name in ["ROG AZOTH", "ROG AZOTH EXTREME II", "ROG AZOTH EXTREME Dongle"] {
            let keyboard = DesktopHID(id: azoth.id, name: name, transport: "USB", isReceiver: false)
            XCTAssertNil(PeripheralModel.match(keyboard, kind: .keyboard))
        }
        for name in ["MX Master 3S", "MX Master 40", "MX Master 4S", "MX Master 4 Receiver"] {
            let mouse = DesktopHID(id: master.id, name: name, transport: "Logi Bolt", isReceiver: false)
            XCTAssertNil(PeripheralModel.match(mouse, kind: .mouse))
        }
        let receiver = DesktopHID(id: master.id, name: master.name, transport: "USB", isReceiver: true)
        XCTAssertNil(PeripheralModel.match(receiver, kind: .mouse))
    }

    func testConnectionTracksSnapshotWithOtherDevicesAndOnUnplug() {
        let internalKeyboard = DesktopHID(id: "internal", name: "Keyboard", transport: "Built-in", isReceiver: false)
        var snapshot = InputSnapshot(keyboards: [internalKeyboard, azoth], mice: [master], receivers: true)
        XCTAssertEqual(PeripheralModel.connected(.azothExtreme, in: snapshot), azoth)
        XCTAssertEqual(PeripheralModel.connected(.mxMaster4, in: snapshot), master)
        snapshot.keyboards = [internalKeyboard]
        snapshot.mice = []
        XCTAssertNil(PeripheralModel.connected(.azothExtreme, in: snapshot))
        XCTAssertNil(PeripheralModel.connected(.mxMaster4, in: snapshot))
    }
}
