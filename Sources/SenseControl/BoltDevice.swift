import Foundation
import IOKit.hid

// HID++ 2.0 Root + Device Name and Type (0x0005).
// https://github.com/Logitech/cpg-docs/tree/master/hidpp20
// https://github.com/pwr-Solaar/Solaar/blob/master/lib/logitech_receiver/hidpp20.py
enum BoltDevice {
    private static let prefix = "usb:046d:c548:"

    enum Kind: UInt8 { case keyboard = 0, mouse = 3, trackball = 5 }

    /// Run on a serial background queue. During quick refreshes query only the
    /// previous slots. A plugged-in receiver or a cached name never counts as live.
    static func inventory(receivers: [DesktopHID], recheck: [DesktopHID]? = nil)
        -> (keyboards: [DesktopHID], mice: [DesktopHID])
    {
        let ids = Set(receivers.filter { $0.isReceiver && $0.id.hasPrefix(prefix) }.map(\.id))
        guard !Thread.isMainThread, !ids.isEmpty else { return ([], []) }

        // Restrict the manager to Bolt's vendor-only interface. Do not open or
        // subscribe to any keyboard, mouse or digitizer interface.
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, 0)
        let match = ["VendorID": 0x046D, "ProductID": 0xC548, "PrimaryUsagePage": 0xFF00, "PrimaryUsage": 1]
        IOHIDManagerSetDeviceMatching(manager, match as CFDictionary)
        guard let devices = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice> else { return ([], []) }
        let deadline = ProcessInfo.processInfo.systemUptime + (recheck == nil ? 4 : 2.5)
        var found: [(kind: Kind, device: DesktopHID)] = []
        for device in devices where ProcessInfo.processInfo.systemUptime < deadline {
            guard let port = IOHIDDeviceGetProperty(device, "LocationID" as CFString) as? Int,
                port != 0 else { continue }
            let receiver = prefix + String(format: "%08x", port)
            let slots = slots(for: receiver, recheck: recheck)
            guard ids.contains(receiver), !slots.isEmpty else { continue }
            found += Channel().scan(device, receiver: receiver, slots: slots, deadline: deadline)
        }
        found.sort { $0.device.id < $1.device.id }
        return (found.filter { $0.kind == .keyboard }.map(\.device), found.filter { $0.kind != .keyboard }.map(\.device))
    }

    static func slots(for receiver: String, recheck: [DesktopHID]?) -> [UInt8] {
        (1...6).filter { slot in recheck?.contains { $0.id == "\(receiver):\(slot)" } ?? true }
    }

    static func metadata(slot: UInt8, query: ([UInt8]) -> [UInt8]?) -> (kind: Kind, name: String)? {
        guard (1...6).contains(slot) else { return nil }
        // Only GET commands are sent. The low nibble (0xC) identifies our
        // transactions so other clients' replies and notifications are ignored.
        func get(_ index: UInt8, _ function: UInt8, _ a: UInt8 = 0, _ b: UInt8 = 0) -> [UInt8]? {
            let request: [UInt8] = [0x10, slot, index, function | 0x0C, a, b, 0]
            guard let reply = query(request), reply.withUnsafeBufferPointer({ matches($0, request) }),
                reply[2] == index else { return nil }
            return Array(reply.dropFirst(4))
        }

        guard let index = get(0, 0, 0, 5)?.first, (1..<0x80).contains(index),
            let type = get(index, 0x20)?.first, let kind = Kind(rawValue: type),
            let length = get(index, 0)?.first, (1...64).contains(length)
        else { return nil }
        var bytes: [UInt8] = []
        while bytes.count < Int(length) {
            guard let part = get(index, 0x10, UInt8(bytes.count)) else { return nil }
            bytes += part.prefix(Int(length) - bytes.count)
        }
        guard let name = String(bytes: bytes, encoding: .utf8)?.trimmingCharacters(in: .whitespaces),
            !name.isEmpty, name.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
        return (kind, name)
    }

    static func matches(_ data: UnsafeBufferPointer<UInt8>, _ request: [UInt8]) -> Bool {
        guard request.count == 7, (data.count == 7 && data[0] == 0x10) || (data.count == 20 && data[0] == 0x11),
            data[1] == request[1] else { return false }
        if data[2] == 0x8F || data[2] == 0xFF {
            // Either protocol version can report an unoccupied slot.
            return data[3] == request[2] && data[4] == request[3]
        }
        return data[2] == request[2] && data[3] == request[3]
    }

    private final class Channel {
        private let mode = "SenseControl.BoltMetadata" as CFString
        private var request: [UInt8] = []
        private var response: [UInt8]?

        func scan(_ device: IOHIDDevice, receiver: String, slots: [UInt8], deadline: TimeInterval)
            -> [(Kind, DesktopHID)]
        {
            guard let loop = CFRunLoopGetCurrent(), IOHIDDeviceOpen(device, 0) == kIOReturnSuccess else { return [] }
            let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: 20)
            IOHIDDeviceScheduleWithRunLoop(device, loop, mode)
            IOHIDDeviceRegisterInputReportCallback(device, buffer, 20, { context, status, _, type, _, data, count in
                guard let context, status == kIOReturnSuccess, type == kIOHIDReportTypeInput,
                    count == 7 || count == 20 else { return }
                let channel = Unmanaged<Channel>.fromOpaque(context).takeUnretainedValue()
                let message = UnsafeBufferPointer(start: data, count: count)
                if matches(message, channel.request) { channel.response = Array(message) }
            }, Unmanaged.passUnretained(self).toOpaque())
            defer {
                IOHIDDeviceUnscheduleFromRunLoop(device, loop, mode)
                IOHIDDeviceRegisterInputReportCallback(device, buffer, 20, nil, nil)
                IOHIDDeviceClose(device, 0)
                buffer.deallocate()
                withExtendedLifetime(self) {}
            }
            var result: [(Kind, DesktopHID)] = []
            for slot in slots {
                if ProcessInfo.processInfo.systemUptime >= deadline { break }
                guard let live = metadata(slot: slot, query: { self.get($0, device, deadline) }) else { continue }
                let item = DesktopHID(id: "\(receiver):\(slot)", name: live.name, transport: "Logi Bolt", isReceiver: false)
                result.append((live.kind, item))
            }
            return result
        }

        private func get(_ packet: [UInt8], _ device: IOHIDDevice, _ deadline: TimeInterval) -> [UInt8]? {
            let now = ProcessInfo.processInfo.systemUptime
            guard now < deadline else { return nil }
            request = packet
            response = nil
            let status = packet.withUnsafeBufferPointer { bytes in
                IOHIDDeviceSetReport(device, kIOHIDReportTypeOutput, 0x10, bytes.baseAddress!, bytes.count)
            }
            guard status == kIOReturnSuccess else { return nil }
            let end = min(deadline, now + 1.25)
            while response == nil {
                let remaining = end - ProcessInfo.processInfo.systemUptime
                guard remaining > 0, CFRunLoopRunInMode(CFRunLoopMode(mode), remaining, true) != .finished
                else { break }
            }
            return response
        }
    }
}
