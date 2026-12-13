import AppKit
import Carbon.HIToolbox
import ControllerCore

enum FocusTarget {
    private static func attribute(_ item: AXUIElement, _ key: CFString) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(item, key, &value) == .success else { return nil }
        return value
    }
    private static func element(_ item: AXUIElement, _ key: CFString) -> AXUIElement? {
        guard let value = attribute(item, key), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }
    static func acceptsInput(pid: pid_t, strict: Bool) -> Bool {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.25)
        let field = element(app, kAXFocusedUIElementAttribute as CFString)
        if let field {
            let role = attribute(field, kAXRoleAttribute as CFString) as? String
            let subrole = attribute(field, kAXSubroleAttribute as CFString) as? String
            guard subrole != "AXSecureTextField", !strict || subrole != "AXSearchField" else { return false }
            if strict && !(["AXTextArea", "AXTextField", "AXComboBox"].contains(role ?? "")) {
                var writable = DarwinBoolean(false)
                AXUIElementIsAttributeSettable(field, kAXSelectedTextAttribute as CFString, &writable)
                guard writable.boolValue || attribute(field, "AXEditable" as CFString) as? Bool == true else {
                    return false
                }
            }
        } else if strict {
            return false
        }
        return true
    }
}

struct KeyStroke {
    let code: CGKeyCode
    let modifiers: CGEventFlags
    init(_ key: Int, _ flags: CGEventFlags = []) {
        code = CGKeyCode(key)
        modifiers = flags
    }
    @discardableResult func emit(_ down: Bool, to pid: pid_t) -> Bool {
        guard pid > 0, let event = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down) else {
            return false
        }
        event.flags = modifiers
        event.postToPid(pid)
        return true
    }
    @discardableResult func post(to pid: pid_t) -> Bool {
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return false }
        return postToProcess(pid)
    }
    @discardableResult func postToProcess(_ pid: pid_t) -> Bool {
        guard pid > 0,
            let down = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true),
            let up = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: false)
        else { return false }
        down.flags = modifiers
        up.flags = modifiers
        down.postToPid(pid)
        up.postToPid(pid)
        return true
    }
}

final class Pointer {
    var left = Stick(), right = Stick()
    var validate: (pid_t) -> Bool = { _ in false }
    private var timer: Timer?
    private var lastTime = 0.0
    private var residualX = 0.0, residualY = 0.0, residualScroll = 0.0
    private var pid: pid_t?
    func start(pid: pid_t, prefs: Preferences) {
        stop()
        self.pid = pid
        lastTime = ProcessInfo.processInfo.systemUptime
        let timer = Timer(timeInterval: 1 / 60.0, repeats: true) { [weak self] _ in self?.tick(prefs) }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }
    func stop() {
        timer?.invalidate()
        timer = nil
        pid = nil
        residualX = 0
        residualY = 0
        residualScroll = 0
    }
    private func tick(_ prefs: Preferences) {
        guard let pid, validate(pid) else {
            stop()
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        let dt = min(0.045, now - lastTime)
        lastTime = now
        let move = left.velocity(deadZone: prefs.deadZone, speed: prefs.pointerSpeed)
        let scroll = right.velocity(deadZone: prefs.deadZone, speed: 1100)
        residualX += move.x * dt
        residualY -= move.y * dt
        residualScroll += scroll.y * dt * (prefs.invertScroll ? -1 : 1)
        let dx = residualX.rounded(.towardZero)
        let dy = residualY.rounded(.towardZero)
        residualX -= dx
        residualY -= dy
        if dx != 0 || dy != 0, let p = CGEvent(source: nil)?.location {
            let end = CGPoint(x: p.x + dx, y: p.y + dy)
            CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: end, mouseButton: .left)?
                .post(tap: .cghidEventTap)
        }
        let lines = Int32(residualScroll)
        residualScroll -= Double(lines)
        if lines != 0 {
            CGEvent(
                scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: lines, wheel2: 0, wheel3: 0)?
                .postToPid(pid)
        }
    }
    func click() {
        guard let pid, validate(pid), let point = CGEvent(source: nil)?.location else { return }
        // Only click elements belonging to the same foreground application.
        var hit: AXUIElement?
        var owner: pid_t = 0
        guard
            AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(point.x), Float(point.y), &hit)
                == .success,
            let hit, AXUIElementGetPid(hit, &owner) == .success, owner == pid, validate(pid)
        else { return }
        for eventType in [CGEventType.leftMouseDown, .leftMouseUp] {
            let e = CGEvent(
                mouseEventSource: nil, mouseType: eventType, mouseCursorPosition: point, mouseButton: .left)
            e?.setIntegerValueField(.mouseEventClickState, value: 1)
            e?.postToPid(pid)
        }
    }
}
