import Foundation
import IOKit.hid

public struct DualSenseInfo: Equatable, Sendable {
    public enum Model: String, Sendable {
        case standard = "DualSense"
        case edge = "DualSense Edge"
    }

    public let model: Model
    public let transport: String?
    public let firmware: String?
    public let hardware: String?
    public let colorCode: String?

    private static let models: [Int: Model] = [0x0CE6: .standard, 0x0DF2: .edge]
    private static let reportID: UInt8 = 0x20
    private static let reportSize = 64

    /// Synchronous feature read. Call off the main thread.
    public static func read() -> DualSenseInfo? {
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, 0)
        let matches = models.keys.map {
            ["VendorID": 0x054C, "ProductID": $0, "PrimaryUsagePage": 1, "PrimaryUsage": 5]
        }
        IOHIDManagerSetDeviceMatchingMultiple(manager, matches as CFArray)
        guard let devices = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice>,
            let device = onlyCandidate(devices),
            let product = IOHIDDeviceGetProperty(device, "ProductID" as CFString) as? NSNumber
        else { return nil }

        let transport = IOHIDDeviceGetProperty(device, "Transport" as CFString) as? String
        // Open only this gamepad, non-exclusively. No input callbacks or output reports.
        guard models[product.intValue] != nil, let link = transportName(transport),
            IOHIDDeviceOpen(device, 0) == kIOReturnSuccess
        else { return DualSenseInfo(productID: product.intValue, transport: transport, report: nil) }
        defer { IOHIDDeviceClose(device, 0) }
        return DualSenseInfo(
            productID: product.intValue, transport: link, report: versionReport(device)
        ) { hardware, firmware in
            DualSenseFactory.colorCode(
                device: device, bluetooth: link == "Bluetooth", hardware: hardware, firmware: firmware)
        }
    }

    // GameController doesn't expose a shared ID for matching a pad to its HID interface.
    static func onlyCandidate<C: Collection>(_ devices: C) -> C.Element? {
        devices.count == 1 ? devices.first : nil
    }

    private static func versionReport(_ device: IOHIDDevice) -> [UInt8]? {
        var bytes = [UInt8](repeating: 0, count: reportSize)
        bytes[0] = reportID
        var length = bytes.count
        let status = IOHIDDeviceGetReport(
            device, kIOHIDReportTypeFeature, CFIndex(reportID), &bytes, &length)
        guard status == kIOReturnSuccess, length == reportSize else { return nil }
        return bytes
    }

    private static func transportName(_ transport: String?) -> String? {
        switch transport?.lowercased() {
        case "usb": return "USB"
        case "bluetooth", "bluetooth low energy", "bluetoothle": return "Bluetooth"
        default: return nil
        }
    }

    init?(
        productID: Int, transport: String?, report: @autoclosure () -> [UInt8]?,
        readColor: (UInt32, UInt32) -> String? = { _, _ in nil }
    ) {
        guard let model = Self.models[productID] else { return nil }
        self.model = model
        self.transport = Self.transportName(transport)
        guard let link = self.transport, let bytes = report(),
            let versions = Self.versions(in: bytes, bluetooth: link == "Bluetooth")
        else {
            hardware = nil
            firmware = nil
            colorCode = nil
            return
        }
        func version(_ value: UInt32) -> String? {
            value == 0 || value == .max ? nil : String(format: "0x%08X", value)
        }
        hardware = version(versions.hardware)
        firmware = version(versions.firmware)
        if hardware != nil, firmware != nil,
            (versions.hardware & 0xFFFF) >= 777, versions.firmware >= 65_655
        {
            let code = readColor(versions.hardware, versions.firmware)
            // Edge and standard share the factory query. Recognize only the
            // three known Edge finishes, never borrow a standard-only code.
            colorCode = model == .standard || ["00", "01", "30"].contains(code ?? "") ? code : nil
        } else {
            colorCode = nil
        }
    }

    // DualSense feature 0x20 layout and Bluetooth checksum
    // https://github.com/torvalds/linux/blob/master/drivers/hid/hid-playstation.c
    private static func versions(in bytes: [UInt8], bluetooth: Bool) -> (hardware: UInt32, firmware: UInt32)?
    {
        guard bytes.count == reportSize, bytes[0] == reportID else { return nil }
        func word(at offset: Int) -> UInt32 {
            bytes[offset..<(offset + 4)].reversed().reduce(0) { ($0 << 8) | UInt32($1) }
        }
        if bluetooth, featureCRC32(bytes.prefix(60)) != word(at: 60) { return nil }
        return (word(at: 24), word(at: 28))  // Offset 44 is the separate update version.
    }

    /// Include the report ID, exclude the four checksum bytes.
    static func featureCRC32(_ payload: ArraySlice<UInt8>, prefix: UInt8 = 0xA3) -> UInt32 {
        var crc = UInt32.max
        for byte in [prefix] + payload {
            crc ^= UInt32(byte)
            for _ in 0..<8 {
                crc = (crc >> 1) ^ ((crc & 1) == 0 ? 0 : 0xEDB8_8320)
            }
        }
        return ~crc
    }
}
