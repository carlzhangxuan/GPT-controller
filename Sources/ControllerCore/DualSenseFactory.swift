import Foundation
import IOKit.hid

// Factory information is not a light-bar color. Request only the factory ID
// (system 0x01 / read 0x13). Never construct, persist or log a serial string.
// Protocol: https://github.com/nsfm/dualsense-ts/blob/main/src/hid/factory_info.ts
enum DualSenseFactory {
    static func query(bluetooth: Bool) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: 64)
        bytes[0] = 0x80
        bytes[1] = 1
        bytes[2] = 0x13
        if bluetooth {
            let crc = DualSenseInfo.featureCRC32(bytes.prefix(60), prefix: 0x53)
            for i in 0..<4 { bytes[60 + i] = UInt8(truncatingIfNeeded: crc >> (8 * i)) }
        }
        return bytes
    }

    static func decode(_ bytes: [UInt8], bluetooth: Bool) -> String? {
        guard bytes.count == 64, bytes.starts(with: [0x81, 1, 0x13, 2]) else { return nil }
        if bluetooth {
            let crc = DualSenseInfo.featureCRC32(bytes.prefix(60))
            guard bytes.suffix(4).reversed().reduce(UInt32(0), { $0 << 8 | UInt32($1) }) == crc
            else { return nil }
        }
        let field = bytes[4..<21]
        guard
            field.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) }),
            field.contains(where: { $0 != field.first })
        else { return nil }
        return String(decoding: bytes[8..<10], as: UTF8.self).uppercased()
    }

    // Called off the input thread for a single verified DualSense or DualSense Edge.
    static func colorCode(device: IOHIDDevice, bluetooth: Bool, hardware: UInt32, firmware: UInt32) -> String?
    {
        guard (777..<0xffff).contains(hardware & 0xffff), (65655..<UInt32.max).contains(firmware) else {
            return nil
        }
        let request = query(bluetooth: bluetooth)
        guard
            IOHIDDeviceSetReport(device, kIOHIDReportTypeFeature, 0x80, request, request.count)
                == kIOReturnSuccess
        else { return nil }
        var response = [UInt8](repeating: 0, count: 64)
        defer { _ = response.withUnsafeMutableBytes { memset_s($0.baseAddress, $0.count, 0, $0.count) } }
        for _ in 0..<4 {
            Thread.sleep(forTimeInterval: 0.05)
            response[0] = 0x81
            var length = response.count
            guard
                IOHIDDeviceGetReport(device, kIOHIDReportTypeFeature, 0x81, &response, &length)
                    == kIOReturnSuccess,
                length == response.count
            else { return nil }
            if let code = decode(response, bluetooth: bluetooth) { return code }
        }
        return nil
    }
}
