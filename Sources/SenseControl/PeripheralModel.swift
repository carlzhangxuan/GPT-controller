import AppKit

/// The receiver identifies a radio, not the product in a paired slot.
/// Match only the current inventory's reported product and device class.
enum PeripheralModel: String, CaseIterable, Identifiable {
    case azothExtreme, mxMaster4

    var id: String { rawValue }
    var name: String {
        switch self {
        case .azothExtreme: return "ROG Azoth Extreme"
        case .mxMaster4: return "MX Master 4"
        }
    }

    var kind: InputKind { self == .azothExtreme ? .keyboard : .mouse }

    var vendorAppName: String {
        switch self {
        case .azothExtreme: return "Armoury Crate Gear"
        case .mxMaster4: return "Logi Options+"
        }
    }

    var vendorAppURL: URL? {
        let bundleID = self == .azothExtreme ? "com.asus.acgearmac" : "com.logi.optionsplus"
        return NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
    }

    static func match(_ device: DesktopHID, kind: InputKind) -> Self? {
        guard !device.isReceiver, device.transport != "Built-in" else { return nil }
        // DesktopHID uses transport:VID:PID:port. Bolt slots keep this prefix.
        // A missing VID is encoded as zero. Never match on a product substring.
        let fields = device.id.split(separator: ":", maxSplits: 2, omittingEmptySubsequences: false)
        let vendor = fields.count > 1 ? UInt16(fields[1], radix: 16) : 0
        let name = device.name.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
        switch kind {
        case .keyboard:
            guard vendor == 0x0b05 || vendor == 0, device.transport != "Logi Bolt",
                ["rog azoth extreme", "asus rog azoth extreme", "rog azoth extreme keyboard"].contains(name)
            else { return nil }
            return .azothExtreme
        case .mouse:
            guard vendor == 0x046d || vendor == 0,
                ["mx master 4", "logi mx master 4", "logitech mx master 4", "mx master 4 for mac"].contains(name)
            else { return nil }
            return .mxMaster4
        default: return nil
        }
    }

    static func connected(_ model: Self, in snapshot: InputSnapshot) -> DesktopHID? {
        let devices = model.kind == .keyboard ? snapshot.keyboards : snapshot.mice
        return devices.first { match($0, kind: model.kind) == model }
    }
}
