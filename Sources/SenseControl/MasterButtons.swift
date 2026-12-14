import Foundation
import IOKit.hid

// HID++ 2.0 REPROG_CONTROLS_V4. Only temporary diversion is allowed.
// https://github.com/pwr-Solaar/Solaar/blob/master/lib/logitech_receiver/hidpp20.py
// https://github.com/TomBadash/Mouser/issues/119 (MX Master 4 control and task IDs)
struct MasterSlot {
    let location: UInt32
    let slot: UInt8
    let name: String

    init?(_ mouse: DesktopHID?) {
        guard let mouse, mouse.transport == "Logi Bolt",
            PeripheralModel.match(mouse, kind: .mouse) == .mxMaster4 else { return nil }
        let fields = mouse.id.split(separator: ":", omittingEmptySubsequences: false)
        guard fields.count == 5, fields.prefix(3) == ["usb", "046d", "c548"],
            fields[3].count == 8, let port = UInt32(fields[3], radix: 16), port > 0,
            fields[4].count == 1, let number = UInt8(fields[4]), (1...6).contains(number)
        else { return nil }
        location = port
        slot = number
        name = mouse.name
    }
}

// Testable without IOKit. Query returns the payload of a correlated response.
final class MasterDiversion {
    static let controls: [Int: UInt16] = [3: 0x0053, 4: 0x0056, 5: 0x01A0, 6: 0x00C3]
    private static let tasks: [Int: UInt16] = [3: 0x003C, 4: 0x003E, 5: 0x0109, 6: 0x009C]
    typealias Query = (UInt8, UInt8, [UInt8]) -> [UInt8]?
    private let target: MasterSlot
    private let query: Query
    private var index: UInt8 = 0
    private var held = Set<Int>()
    private(set) var owned = Set<Int>()
    // Options+ can already have a button reporting through Bolt. In that
    // case listen to its button snapshots only. No write, restore or raw XY.
    private var shared = [Int: UInt16]()
    var listening: Set<Int> { owned.union(shared.keys) }

    init(_ target: MasterSlot, query: @escaping Query) {
        self.target = target
        self.query = query
    }

    private func feature() -> UInt8? {
        let live = BoltDevice.metadata(slot: target.slot) { [query] request in
            guard let data = query(request[2], request[3] & 0xF0, Array(request.suffix(3))),
                data.count == 3 || data.count == 16 else { return nil }
            return [data.count == 3 ? 0x10 : 0x11, request[1], request[2], request[3]] + data
        }
        guard live?.kind == .mouse, live?.name == target.name,
            let feature = query(0, 0, [0x1B, 0x04])?.first, (1..<0x40).contains(feature)
        else { return nil }
        return feature
    }

    private func bytes(_ cid: UInt16) -> [UInt8] { [UInt8(cid >> 8), UInt8(truncatingIfNeeded: cid)] }

    private func flags(_ cid: UInt16) -> UInt16? {
        guard let status = query(index, 0x20, bytes(cid)), status.count >= 6,
            status.starts(with: bytes(cid)) else { return nil }
        let mapping = Array(status[3...4])
        guard mapping == [0, 0] || mapping == bytes(cid) else { return nil }
        return UInt16(status[2]) | (UInt16(status[5]) << 8)
    }

    private func matches(_ cid: UInt16, diverted: Bool) -> Bool {
        guard let bits = flags(cid) else { return false }
        return bits == (diverted ? 1 : 0)
    }

    // Only change the temporary bit (0x02 = valid, 0x01 = on).
    // A zero remap field leaves the existing target untouched.
    private func set(_ cid: UInt16, diverted: Bool) {
        _ = query(index, 0x30, bytes(cid) + [diverted ? 3 : 2, 0, 0])
    }

    func acquire(_ requested: Set<Int>, active: () -> Bool) {
        guard !requested.isDisjoint(with: Self.controls.keys), active(), let feature = feature(),
            let count = query(feature, 0, [])?.first, (1...32).contains(count) else { return }
        index = feature
        var capabilities = [UInt16: (flags: UInt8, task: UInt16)]()
        for n in 0..<count {
            guard active(), let info = query(index, 0x10, [n]), info.count >= 9 else { return }
            let cid = UInt16(info[0]) << 8 | UInt16(info[1])
            guard capabilities[cid] == nil else { return }
            capabilities[cid] = (info[4], UInt16(info[2]) << 8 | UInt16(info[3]))
        }
        for button in requested.sorted() {
            guard let cid = Self.controls[button], let info = capabilities[cid],
                info.flags & 0xA0 == 0x20, info.task == Self.tasks[button] else { continue }
            guard active(), self.feature() == index else { return }
            guard let mode = flags(cid), active() else { continue }
            // 0x101 and 0x111 are the modes reported by the attached MX 4.
            // Only consume button changes (function 0), never motion reports.
            if [0x01, 0x11, 0x101, 0x111].contains(mode) {
                shared[button] = mode
                continue
            }
            // Ordinary side buttons already delivered by macOS stay native.
            guard button >= 5, mode == 0 else { continue }
            set(cid, diverted: true)
            // Keep the cleanup obligation even if the acknowledgement was lost.
            owned.insert(button)
            if !matches(cid, diverted: true) { restore(); return }
        }
    }

    func verified() -> Bool {
        !listening.isEmpty && feature() == index &&
            owned.allSatisfy { matches(Self.controls[$0]!, diverted: true) } &&
            shared.allSatisfy { flags(Self.controls[$0.key]!) == $0.value }
    }

    func restore() {
        guard !owned.isEmpty, feature() == index else { return }
        for button in owned.sorted() {
            let cid = Self.controls[button]!
            // If a different application changed this control, leave it alone.
            guard matches(cid, diverted: true) else { continue }
            set(cid, diverted: false)
            if matches(cid, diverted: false) { owned.remove(button) }
        }
    }

    func notification(_ report: UnsafeBufferPointer<UInt8>, emit: (Int, Bool) -> Void) {
        guard report.count == 20, report[0] == 0x11, report[1] == target.slot, index != 0,
            report[2] == index, report[3] == 0 else { return }
        let cids = stride(from: 4, through: 10, by: 2).map { UInt16(report[$0]) << 8 | UInt16(report[$0 + 1]) }
        let next = listening.filter { cids.contains(Self.controls[$0]!) }
        for button in held.subtracting(next) { emit(button, false) }
        for button in next.subtracting(held) { emit(button, true) }
        held = next
    }
}

final class MasterButtons {
    private let queue = DispatchQueue(label: "SenseControl.MXMaster4", qos: .userInitiated)
    private let pending = DispatchGroup()
    private var current: MasterChannel?

    func configure(mouse: DesktopHID?, buttons: Set<Int>, receive: @escaping (Int, Bool) -> Void,
        unavailable: @escaping (Set<Int>) -> Void) {
        precondition(Thread.isMainThread)
        current?.cancel()
        current = nil
        guard !buttons.isEmpty else { return }
        guard let slot = MasterSlot(mouse), !buttons.isDisjoint(with: MasterDiversion.controls.keys) else {
            unavailable(buttons)
            return
        }
        let channel = MasterChannel(slot)
        current = channel
        queue.async(group: pending) { [weak self] in
            guard !channel.cancelled else { return }
            channel.run(buttons, receive: { [weak self] button, down in
                DispatchQueue.main.async { [weak self] in
                    if self?.current === channel { receive(button, down) }
                }
            }, unavailable: { [weak self] failed in
                DispatchQueue.main.async { [weak self] in
                    if self?.current === channel { unavailable(failed) }
                }
            })
        }
    }

    func stop() {
        current?.cancel()
        current = nil
        // Never wait on a main-thread callback to return control to the mouse.
        _ = pending.wait(timeout: .now() + 1.2)
    }

    deinit { stop() }
}

// Single worker owns the HID handle and run loop, including cleanup. New
// sessions queue behind restoration, even if the UI changes profiles rapidly.
private final class MasterChannel {
    private let target: MasterSlot
    private let mode = "SenseControl.MasterButtons" as CFString
    private let lock = NSLock()
    private var stopping = false
    private var request = [UInt8]()
    private var softwareID: UInt8 = 0x0D
    private var response: [UInt8]?
    private var notification: ((UnsafeBufferPointer<UInt8>) -> Void)?
    private var deadline = 0.0
    private var restoring = false
    private var disconnected = false
    private var now: Double { ProcessInfo.processInfo.systemUptime }
    var cancelled: Bool { lock.withLock { stopping } }
    func cancel() { lock.withLock { stopping = true } }
    init(_ target: MasterSlot) { self.target = target }

    func run(_ buttons: Set<Int>, receive: @escaping (Int, Bool) -> Void, unavailable: (Set<Int>) -> Void) {
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, 0)
        let filter = ["VendorID": 0x046D, "ProductID": 0xC548, "PrimaryUsagePage": 0xFF00, "PrimaryUsage": 1]
        IOHIDManagerSetDeviceMatching(manager, filter as CFDictionary)
        let devices = (IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice>)?.filter {
            IOHIDDeviceGetProperty($0, "LocationID" as CFString) as? UInt32 == target.location
        }
        guard let devices, devices.count == 1, let device = devices.first, !cancelled,
            let loop = CFRunLoopGetCurrent(), IOHIDDeviceOpen(device, 0) == kIOReturnSuccess
        else { unavailable(buttons); return }

        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: 20)
        IOHIDDeviceScheduleWithRunLoop(device, loop, mode)
        IOHIDDeviceRegisterInputReportCallback(device, buffer, 20, { context, status, _, type, _, data, count in
            guard let context, status == kIOReturnSuccess, type == kIOHIDReportTypeInput,
                count == 7 || count == 20 else { return }
            let channel = Unmanaged<MasterChannel>.fromOpaque(context).takeUnretainedValue()
            channel.ingest(UnsafeBufferPointer(start: data, count: count))
        }, Unmanaged.passUnretained(self).toOpaque())
        let lease = MasterDiversion(target) { [unowned self] feature, function, data in
            self.exchange(device, feature, function, data)
        }
        defer {
            notification = nil
            restoring = true
            deadline = now + 0.85
            lease.restore()
            // Retry a lost response only after checking ownership again.
            if !lease.owned.isEmpty, !disconnected, now < deadline { lease.restore() }
            IOHIDDeviceUnscheduleFromRunLoop(device, loop, mode)
            IOHIDDeviceRegisterInputReportCallback(device, buffer, 20, nil, nil)
            IOHIDDeviceClose(device, 0)
            buffer.deallocate()
            withExtendedLifetime(self) {}
        }
        deadline = now + 3
        lease.acquire(buttons) { !self.cancelled && !self.disconnected }
        guard !cancelled, !disconnected, lease.verified() else { unavailable(buttons); return }
        unavailable(buttons.subtracting(lease.listening))
        notification = { lease.notification($0, emit: receive) }
        var check = now + 2
        while !cancelled && !disconnected {
            guard CFRunLoopRunInMode(CFRunLoopMode(mode), 0.05, true) != .finished else { break }
            if now >= check {
                deadline = now + 0.65
                guard lease.verified() else { break }
                check = now + 2
            }
        }
        if !cancelled { unavailable(buttons) }
    }

    private func ingest(_ bytes: UnsafeBufferPointer<UInt8>) {
        guard bytes[1] == target.slot else { return }
        if bytes[2] == 0x40 || bytes[2] == 0x41 { disconnected = true; return }
        if bytes[3] == 0 && bytes[2] < 0x40 { notification?(bytes); return }
        guard request.count >= 4 else { return }
        if bytes[2] == request[2], bytes[3] == request[3] {
            response = Array(bytes.dropFirst(4))
        } else if bytes[2] == 0xFF || bytes[2] == 0x8F, bytes[3] == request[2], bytes[4] == request[3] {
            response = []
        }
    }

    private func exchange(_ device: IOHIDDevice, _ feature: UInt8, _ function: UInt8, _ data: [UInt8]) -> [UInt8]? {
        guard !disconnected, restoring || !cancelled, now < deadline else { return nil }
        // Rotate the transaction tag to reject a delayed reply from the
        // preceding call. Reserve 0x0C for BoltDevice's metadata scanner.
        softwareID = softwareID == 0x0E ? 0x0D : 0x0E
        let report: UInt8 = data.count > 3 ? 0x11 : 0x10
        request = [report, target.slot, feature, function | softwareID] + data
        request += Array(repeating: 0, count: (report == 0x11 ? 20 : 7) - request.count)
        response = nil
        guard request.withUnsafeBufferPointer({
            IOHIDDeviceSetReport(device, kIOHIDReportTypeOutput, CFIndex(report), $0.baseAddress!, $0.count)
        }) == kIOReturnSuccess else { return nil }
        let until = min(deadline, now + 0.18)
        while response == nil {
            let remaining = until - now
            guard !disconnected, remaining > 0,
                CFRunLoopRunInMode(CFRunLoopMode(mode), remaining, true) != .finished else { return nil }
        }
        return response?.isEmpty == false ? response : nil
    }
}
