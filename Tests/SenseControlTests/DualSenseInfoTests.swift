import XCTest

@testable import ControllerCore

final class DualSenseInfoTests: XCTestCase {
    // Synthetic feature data. The final four bytes are the little-endian result
    // of zlib.crc32 over 0xA3 followed by the first 60 bytes of the report.
    private var report: [UInt8] {
        var bytes = [UInt8](repeating: 0, count: 64)
        bytes[0] = 0x20
        bytes[24..<28] = [0x78, 0x56, 0x34, 0x12]
        bytes[28..<32] = [0xEF, 0xCD, 0xAB, 0x90]
        bytes[44..<46] = [0x34, 0x12]
        bytes[60..<64] = [0xB0, 0x2F, 0xE8, 0x6A]
        return bytes
    }

    func testRequiresExactlyOneDeviceEvenWhenModelsMatch() {
        XCTAssertNil(DualSenseInfo.onlyCandidate([Int]()))
        XCTAssertEqual(DualSenseInfo.onlyCandidate([0x0CE6]), 0x0CE6)
        XCTAssertNil(DualSenseInfo.onlyCandidate([0x0CE6, 0x0CE6]))
        XCTAssertNil(DualSenseInfo.onlyCandidate([0x0CE6, 0x0DF2]))
    }

    func testBluetoothFirmwareIsDistinctFromUpdateVersion() throws {
        let info = try XCTUnwrap(
            DualSenseInfo(productID: 0x0CE6, transport: "Bluetooth", report: report) { hw, fw in
                XCTAssertEqual(hw, 0x1234_5678)
                XCTAssertEqual(fw, 0x90AB_CDEF)
                return "01"
            })
        XCTAssertEqual(info.model, .standard)
        XCTAssertEqual(info.transport, "Bluetooth")
        XCTAssertEqual(info.hardware, "0x12345678")
        XCTAssertEqual(info.firmware, "0x90ABCDEF")
        XCTAssertEqual(info.colorCode, "01")
    }

    func testFeatureChecksumPrefixes() {
        XCTAssertEqual(DualSenseInfo.featureCRC32(report.prefix(60)), 0x6AE8_2FB0)
        XCTAssertEqual(DualSenseInfo.featureCRC32(report.prefix(60), prefix: 0x53), 0x43A9_1399)
    }

    func testFactoryQueryRequestsOnlyFactoryInformation() {
        var expected = [UInt8](repeating: 0, count: 64)
        expected[0..<3] = [0x80, 0x01, 0x13]
        XCTAssertEqual(DualSenseFactory.query(bluetooth: false), expected)
        expected[60..<64] = [0xBA, 0x31, 0x07, 0x5A]
        XCTAssertEqual(DualSenseFactory.query(bluetooth: true), expected)
    }

    // Placeholder bytes surround an intentionally unknown color code. The checksum
    // was calculated independently with zlib.crc32 using the inbound 0xA3 prefix.
    private var factoryReply: [UInt8] {
        var bytes = [UInt8](repeating: 0, count: 64)
        bytes[0..<4] = [0x81, 0x01, 0x13, 0x02]
        for index in 4..<21 { bytes[index] = 0x58 }
        bytes[8..<10] = [0x71, 0x39]
        bytes[60..<64] = [0x55, 0x9A, 0x1D, 0xF3]
        return bytes
    }

    func testFactoryDecodeReturnsOnlyTwoColorCharactersEvenWhenUnknown() {
        XCTAssertEqual(DualSenseFactory.decode(factoryReply, bluetooth: true), "Q9")
        var usb = factoryReply
        usb[60..<64] = [0, 0, 0, 0]
        XCTAssertEqual(DualSenseFactory.decode(usb, bluetooth: false), "Q9")
        usb[8..<10] = [0x30, 0x31]
        XCTAssertEqual(DualSenseFactory.decode(usb, bluetooth: false), "01")
    }

    func testFactoryDecodeRejectsOtherCommandsAndUnconfirmedResponses() {
        // Use USB so an invalid checksum cannot mask a missing header check.
        let valid = factoryReply
        for index in 0..<4 {
            for byte in UInt8.min...UInt8.max where byte != valid[index] {
                var other = valid
                other[index] = byte
                XCTAssertNil(DualSenseFactory.decode(other, bluetooth: false))
            }
        }
        for malformed in [[], Array(valid.dropLast()), valid + [0]] {
            XCTAssertNil(DualSenseFactory.decode(malformed, bluetooth: false))
        }
    }

    func testFactoryDecodeRejectsInvalidOrUniformFields() {
        for index in [4, 8, 9, 20] {
            var bytes = factoryReply
            bytes[index] = 0
            XCTAssertNil(DualSenseFactory.decode(bytes, bluetooth: false))
        }
        var uniform = factoryReply
        uniform[8..<10] = [0x58, 0x58]
        XCTAssertNil(DualSenseFactory.decode(uniform, bluetooth: false))
    }

    func testFactoryBluetoothRejectsCorruptedPayloadAndChecksum() {
        for index in [8, 59, 60, 63] {
            var bytes = factoryReply
            bytes[index] ^= 1
            XCTAssertNil(DualSenseFactory.decode(bytes, bluetooth: true))
        }
    }

    func testColorReadRequiresSupportedHardwareAndFirmware() throws {
        var baseline = report
        baseline[24..<28] = [9, 3, 2, 1]
        baseline[28..<32] = [0x77, 0, 1, 0]
        let info = try XCTUnwrap(
            DualSenseInfo(productID: 0x0CE6, transport: "USB", report: baseline) { _, _ in "02" })
        XCTAssertEqual(info.colorCode, "02")

        for code in ["00", "01", "30", "03", "Z9"] {
            let edge = try XCTUnwrap(
                DualSenseInfo(productID: 0x0DF2, transport: "USB", report: baseline) { _, _ in code })
            XCTAssertEqual(edge.colorCode, ["00", "01", "30"].contains(code) ? code : nil)
        }
        var oldHardware = baseline
        oldHardware[24] -= 1
        var oldFirmware = baseline
        oldFirmware[28] -= 1
        for (product, link, bytes) in [
            (0x0CE6, "USB", oldHardware), (0x0CE6, "USB", oldFirmware),
            (0x0CE6, "Bluetooth", baseline),  // Invalid CRC.
        ] {
            let blocked = try XCTUnwrap(
                DualSenseInfo(productID: product, transport: link, report: bytes) { _, _ in
                    XCTFail("Unexpected color query")
                    return nil
                })
            XCTAssertNil(blocked.colorCode)
        }
    }

    func testBluetoothChecksPayloadAndChecksum() throws {
        for offset in [1, 28, 59, 60, 63] {
            var bytes = report
            bytes[offset] ^= 1
            let info = try XCTUnwrap(
                DualSenseInfo(productID: 0x0DF2, transport: "Bluetooth", report: bytes))
            XCTAssertEqual(info.model, .edge)
            XCTAssertEqual(info.transport, "Bluetooth")
            XCTAssertNil(info.firmware)
            XCTAssertNil(info.hardware)
        }
    }

    func testUSBEdgeDoesNotRequireBluetoothChecksum() throws {
        var bytes = report
        bytes[60..<64] = [0, 0, 0, 0]
        bytes[24..<28] = [3, 0, 0, 0]
        let info = try XCTUnwrap(DualSenseInfo(productID: 0x0DF2, transport: "USB", report: bytes))
        XCTAssertEqual(info.model, .edge)
        XCTAssertEqual(info.transport, "USB")
        XCTAssertEqual(info.hardware, "0x00000003")
        XCTAssertEqual(info.firmware, "0x90ABCDEF")
    }

    func testUnavailableOrMalformedReportPreservesOnlyModelAndLink() throws {
        var wrongID = report
        wrongID[0] = 0x09
        var blank = report
        blank[24..<32] = [0, 0, 0, 0, 255, 255, 255, 255]
        let invalid: [[UInt8]?] = [nil, [], Array(report.dropLast()), report + [0], wrongID, blank]
        for bytes in invalid {
            let info = try XCTUnwrap(DualSenseInfo(productID: 0x0CE6, transport: "USB", report: bytes))
            XCTAssertEqual(info.model, .standard)
            XCTAssertEqual(info.transport, "USB")
            XCTAssertNil(info.firmware)
            XCTAssertNil(info.hardware)
        }
    }

    func testUnknownProductOrTransportNeverReadsReport() throws {
        func unexpectedRead() -> [UInt8]? {
            XCTFail("Unexpected feature read")
            return nil
        }
        XCTAssertNil(DualSenseInfo(productID: 0xFFFF, transport: "USB", report: unexpectedRead()))
        for link in [nil, "Other"] {
            let info = try XCTUnwrap(
                DualSenseInfo(productID: 0x0CE6, transport: link, report: unexpectedRead()))
            XCTAssertEqual(info.model, .standard)
            XCTAssertNil(info.transport)
            XCTAssertNil(info.firmware)
            XCTAssertNil(info.hardware)
        }
    }
}
