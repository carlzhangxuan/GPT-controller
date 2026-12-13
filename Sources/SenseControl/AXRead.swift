import AppKit

enum AXRead {
    static func read(_ node: AXUIElement, _ key: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(node, key as CFString, &value) == .success else { return nil }
        return value
    }
    static func element(_ node: AXUIElement, _ key: String) -> AXUIElement? {
        guard let result = read(node, key), CFGetTypeID(result) == AXUIElementGetTypeID() else { return nil }
        return (result as! AXUIElement)
    }
    static func controlFrame(_ node: AXUIElement) -> CGRect? {
        guard let pos = read(node, kAXPositionAttribute), CFGetTypeID(pos) == AXValueGetTypeID(),
            let size = read(node, kAXSizeAttribute), CFGetTypeID(size) == AXValueGetTypeID()
        else { return nil }
        var origin = CGPoint.zero
        var dimensions = CGSize.zero
        guard AXValueGetValue(pos as! AXValue, .cgPoint, &origin),
            AXValueGetValue(size as! AXValue, .cgSize, &dimensions),
            dimensions.width > 0, dimensions.height > 0
        else { return nil }
        return CGRect(origin: origin, size: dimensions)
    }
}
