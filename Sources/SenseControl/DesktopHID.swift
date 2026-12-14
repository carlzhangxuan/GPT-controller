import Foundation
import IOKit

struct DesktopHID: Equatable, Identifiable {
    let id: String
    let name: String
    let transport: String
    let isReceiver: Bool

    // Read published metadata only. Don't open input devices, listen for events,
    // inspect keystrokes, query serial numbers or require Input Monitoring.
    static func inventory() -> (keyboards: [Self], mice: [Self]) {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOHIDDevice"), &iterator)
            == KERN_SUCCESS else { return ([], []) }
        defer { IOObjectRelease(iterator) }

        var endpoints: [Endpoint] = []
        while case let entry = IOIteratorNext(iterator), entry != 0 {
            defer { IOObjectRelease(entry) }
            if let endpoint = Endpoint(property: { key in
                IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?
                    .takeRetainedValue()
            }) {
                endpoints.append(endpoint)
            }
        }
        return classify(endpoints)
    }

    struct Endpoint {
        let device: DesktopHID
        let mouse: Bool

        init?(property: (String) -> Any?) {
            guard property("PrimaryUsagePage") as? Int == 1,
                let usage = property("PrimaryUsage") as? Int, usage == 2 || usage == 6,
                let name = (property("Product") as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                !name.isEmpty, property("VirtualHIDDevice") as? Bool != true
            else { return nil }

            let product = name.lowercased()
            let maker = property("Manufacturer") as? String ?? ""
            // KVM bridges, composite trackpads and remappers can all advertise keyboard interfaces.
            let pad = product.contains("trackpad") || product.contains("touchpad")
            guard !product.contains("virtual"), maker.lowercased() != "bridgesil",
                !pad || (usage == 6 && product.contains("keyboard"))
            else { return nil }

            let transport: String
            let link = property("Built-In") as? Bool == true ? "built-in" : property("Transport") as? String
            switch link?.lowercased() {
            case "usb": transport = "USB"
            case "bluetooth", "bluetooth low energy", "bluetoothle": transport = "Bluetooth"
            case "spi", "i2c", "built-in", "internal": transport = "Built-in"
            default: return nil
            }
            let vendor = property("VendorID") as? Int ?? 0
            let model = property("ProductID") as? Int ?? 0
            let location = property("LocationID") as? Int ?? 0
            let port = String(format: ":%04x:%04x:%08x", vendor, model, location)
            let id = transport.lowercased() + port + (location == 0 ? ":" + product : "")
            let receiver = transport == "USB" && ["receiver", "dongle", "logi bolt", "unifying"].contains {
                product.contains($0)
            }
            let label = product == "usb receiver" && !maker.isEmpty ? "\(maker) \(name)" : name
            device = DesktopHID(id: id, name: label, transport: transport, isReceiver: receiver)
            mouse = usage == 2
        }
    }

    static func classify(_ endpoints: [Endpoint]) -> (keyboards: [Self], mice: [Self]) {
        var keyboards: [Self] = []
        var mice: [Self] = []
        // Group by physical port, not interface. An NKRO keyboard can have two
        // keyboard interfaces, and a gaming mouse can also emit macro keys.
        for group in Dictionary(grouping: endpoints, by: { $0.device.id }).values {
            guard let device = group.first?.device else { continue }
            let hasMouse = group.contains(where: \.mouse)
            if device.isReceiver {
                // A receiver can remain attached when every paired device is asleep or gone.
                if hasMouse { mice.append(device) }
                continue
            }
            let name = device.name.lowercased()
            if name.contains("keyboard") || name.contains("azoth") {
                if group.contains(where: { !$0.mouse }) { keyboards.append(device) }
            } else if hasMouse {
                mice.append(device)
            } else if !name.contains("mouse") && !name.contains("trackball") {
                keyboards.append(device)
            }
        }
        func ordered(_ lhs: Self, _ rhs: Self) -> Bool {
            if lhs.isReceiver != rhs.isReceiver { return !lhs.isReceiver }
            if (lhs.transport == "Built-in") != (rhs.transport == "Built-in") { return rhs.transport == "Built-in" }
            return lhs.id < rhs.id
        }
        return (keyboards.sorted(by: ordered), mice.sorted(by: ordered))
    }
}
