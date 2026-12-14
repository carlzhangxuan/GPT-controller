import Foundation
import IOKit

/// A USB bridge alone cannot identify a strip. Identification is performed by
/// StripPort only after the user chooses to connect to one unambiguous candidate.
public struct StripDevice: Equatable {
    public let path: String
    public let registryID: UInt64

    public init?(path: String, registryID: UInt64, vendor: Int, product: Int, name: String) {
        let prefix = "/dev/cu.usbserial-"
        let suffix = path.dropFirst(prefix.count)
        guard vendor == 0x1A86, product == 0x7523, name == "USB Serial",
              registryID != 0, path.hasPrefix(prefix), !suffix.isEmpty,
              suffix.allSatisfy({ $0.isASCII && $0.isHexDigit }) else { return nil }
        self.path = path
        self.registryID = registryID
    }

    public static func find() -> [Self] {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOSerialBSDClient"),
                                           &iterator) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iterator) }
        var devices = [Self]()
        while case let serial = IOIteratorNext(iterator), serial != 0 {
            defer { IOObjectRelease(serial) }
            guard let path = property(serial, "IOCalloutDevice") as? String,
                  path.hasPrefix("/dev/cu.usbserial-") else { continue }
            var node: io_registry_entry_t = 0
            guard IORegistryEntryGetParentEntry(serial, kIOServicePlane, &node) == KERN_SUCCESS else { continue }
            defer { IOObjectRelease(node) }
            while IOObjectConformsTo(node, "IOUSBHostDevice") == 0 {
                var parent: io_registry_entry_t = 0
                guard IORegistryEntryGetParentEntry(node, kIOServicePlane, &parent) == KERN_SUCCESS else { break }
                IOObjectRelease(node)
                node = parent
            }
            var identity: UInt64 = 0
            guard IOObjectConformsTo(node, "IOUSBHostDevice") != 0,
                  IORegistryEntryGetRegistryEntryID(node, &identity) == KERN_SUCCESS,
                  let vendor = property(node, "idVendor") as? Int,
                  let product = property(node, "idProduct") as? Int,
                  let name = property(node, "USB Product Name") as? String,
                  let candidate = Self(path: path, registryID: identity, vendor: vendor, product: product,
                                       name: name) else { continue }
            devices.append(candidate)
        }
        return devices
    }

    private static func property(_ node: io_registry_entry_t, _ key: String) -> Any? {
        IORegistryEntryCreateCFProperty(node, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }
}
