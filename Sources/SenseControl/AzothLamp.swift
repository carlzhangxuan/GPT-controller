import CryptoKit
import Foundation
import IOKit.hid

// USB HID Usage Tables, Lighting and Illumination (0x59), HUTRR84.
// Report IDs and sizes are specific to the verified Azoth Extreme USB interface.
// This device has a separate keyboard interface. Never open it or read key events.
protocol LampTransport: AnyObject {
    func read(_ id: UInt8, count: Int) throws -> [UInt8]
    func write(_ bytes: [UInt8]) throws
}

enum LampFailure: Error, Equatable {
    case unavailable, unsupported, read, write, restore
    var message: String {
        switch self {
        case .unavailable: return "Connect one Azoth Extreme by USB."
        case .unsupported: return "This lighting interface is unsupported."
        case .read: return "Couldn’t read the keyboard lighting capabilities."
        case .write: return "Lighting update failed. Check the USB connection."
        case .restore: return "Couldn’t return light control. Reconnect the keyboard."
        }
    }
}

final class AzothUSB: LampTransport {
    private let device: IOHIDDevice

    init() throws {
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, 0)
        let matching = ["VendorID": 0x0B05, "ProductID": 0x1B3F, "PrimaryUsagePage": 0x59, "PrimaryUsage": 1]
        IOHIDManagerSetDeviceMatching(manager, matching as CFDictionary)
        guard let targets = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice>,
            targets.count == 1, let target = targets.first,
            IOHIDDeviceGetProperty(target, "Transport" as CFString) as? String == "USB"
        else { throw LampFailure.unavailable }

        // The same marketing name or VID/PID alone cannot guarantee packet compatibility.
        guard let descriptor = IOHIDDeviceGetProperty(target, "ReportDescriptor" as CFString) as? Data,
            SHA256.hash(data: descriptor).map({ String(format: "%02x", $0) }).joined() ==
                "6ae88aeb15120171f2112d116c2bc987a173368b6197dbce3b87bcdbde9c9d8d"
        else { throw LampFailure.unsupported }
        guard IOHIDDeviceOpen(target, 0) == kIOReturnSuccess else { throw LampFailure.unavailable }
        device = target
    }

    deinit { IOHIDDeviceClose(device, 0) }

    func read(_ id: UInt8, count: Int) throws -> [UInt8] {
        var length = count
        var bytes = [UInt8](repeating: 0, count: count)
        bytes[0] = id
        guard IOHIDDeviceGetReport(device, kIOHIDReportTypeFeature, Int(id), &bytes, &length) == kIOReturnSuccess,
            length == count, bytes[0] == id else { throw LampFailure.read }
        return bytes
    }

    func write(_ bytes: [UInt8]) throws {
        let result = bytes.withUnsafeBufferPointer {
            IOHIDDeviceSetReport(device, kIOHIDReportTypeFeature, Int(bytes[0]), $0.baseAddress!, bytes.count)
        }
        guard result == kIOReturnSuccess else { throw LampFailure.write }
    }
}

struct LampRGB: Equatable {
    let red, green, blue: UInt8
    init(_ red: UInt8, _ green: UInt8, _ blue: UInt8) {
        self.red = red
        self.green = green
        self.blue = blue
    }
    var channels: [UInt8] { [red, green, blue, 255] }
}

final class AzothLamp {
    private let transport: LampTransport
    private let minimum: TimeInterval
    private let columns: [Int]
    private var lastUpdate = -Double.infinity
    private var controlling = false
    private let now: () -> TimeInterval
    private let wait: (TimeInterval) -> Void

    init(_ transport: LampTransport, now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
         wait: @escaping (TimeInterval) -> Void = Thread.sleep(forTimeInterval:)) throws {
        self.transport = transport
        self.wait = wait
        self.now = now
        let info = try transport.read(1, count: 23)
        func value(_ bytes: [UInt8], _ start: Int) -> Int {
            (0..<4).reduce(0) { $0 | (Int(bytes[start + $1]) << (8 * $1)) }
        }
        guard info.count == 23, info[0...2] == [1, 81, 0], value(info, 15) == 1,
            (1...100_000).contains(value(info, 19)) else { throw LampFailure.unsupported }
        minimum = TimeInterval(value(info, 19)) / 1_000_000
        // Use the lamp coordinates for the gradient. Input bindings are static
        // key identities; no reports containing actual keypresses are needed.
        var positions = [Int]()
        for index in 0..<81 {
            try transport.write([2, UInt8(index), 0])
            let lamp = try transport.read(3, count: 29)
            guard lamp.count == 29, lamp[0...2] == [3, UInt8(index), 0],
                lamp[23...27] == [255, 255, 255, 255, 1], value(lamp, 3) <= value(info, 3)
            else { throw LampFailure.unsupported }
            positions.append(value(lamp, 3))
        }
        guard let low = positions.min(), let high = positions.max(), high > low else {
            throw LampFailure.unsupported
        }
        columns = positions.map { Int((Double($0 - low) * 15 / Double(high - low)).rounded()) }
    }

    func show(_ colors: [LampRGB]) throws {
        guard colors.count == 16 else { throw LampFailure.unsupported }
        do {
            if !controlling {
                controlling = true
                try transport.write([6, 0])
                lastUpdate = now()
            }
            let delay = minimum - (now() - lastUpdate)
            if delay > 0 { wait(delay) }
            if colors.allSatisfy({ $0 == colors[0] }) {
                try transport.write([5, 1, 0, 0, 80, 0] + colors[0].channels)
            } else {
                // Report 4 has eight fixed ID slots followed by eight RGBI slots.
                // Only the last packet commits the frame to the LEDs.
                for start in stride(from: 0, to: columns.count, by: 8) {
                    let count = min(8, columns.count - start)
                    var report = [UInt8](repeating: 0, count: 51)
                    report[0] = 4
                    report[1] = UInt8(count)
                    report[2] = start + count == columns.count ? 1 : 0
                    for i in 0..<count {
                        report[3 + i * 2] = UInt8(start + i)
                        let base = 19 + i * 4
                        report.replaceSubrange(base..<(base + 4), with: colors[columns[start + i]].channels)
                    }
                    try transport.write(report)
                }
            }
            lastUpdate = now()
        } catch {
            try restore()
            throw error
        }
    }

    func restore() throws {
        guard controlling else { return }
        do { try transport.write([6, 1]) }
        catch { throw LampFailure.restore }
        controlling = false
    }

    deinit { try? restore() }
}
