import AppKit
import Carbon.HIToolbox

struct FocusTarget {
    let pid: pid_t
    let field: AXUIElement?
    let window: AXUIElement?
    private static func attribute(_ item: AXUIElement, _ key: CFString) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(item, key, &value) == .success else { return nil }
        return value
    }
    private static func element(_ item: AXUIElement, _ key: CFString) -> AXUIElement? {
        guard let value = attribute(item, key), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }
    static func capture(pid: pid_t, strict: Bool) -> FocusTarget? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.25)
        let field = element(app, kAXFocusedUIElementAttribute as CFString)
        let window = element(app, kAXFocusedWindowAttribute as CFString)
        if let field {
            let role = attribute(field, kAXRoleAttribute as CFString) as? String
            let subrole = attribute(field, kAXSubroleAttribute as CFString) as? String
            guard subrole != "AXSecureTextField" else { return nil }
            if strict && !(["AXTextArea", "AXTextField", "AXComboBox"].contains(role ?? "")) {
                var writable = DarwinBoolean(false)
                AXUIElementIsAttributeSettable(field, kAXSelectedTextAttribute as CFString, &writable)
                guard writable.boolValue || attribute(field, "AXEditable" as CFString) as? Bool == true else {
                    return nil
                }
            }
        } else if strict {
            return nil
        }
        return FocusTarget(pid: pid, field: field, window: window)
    }
    func matches(_ other: FocusTarget?) -> Bool {
        guard let other, pid == other.pid else { return false }
        return Self.same(field, other.field) && Self.same(window, other.window)
    }
    private static func same(_ a: AXUIElement?, _ b: AXUIElement?) -> Bool {
        if let a, let b { return CFEqual(a, b) }
        return a == nil && b == nil
    }
}

struct KeyStroke {
    let code: CGKeyCode
    let modifiers: CGEventFlags
    init(_ key: Int, _ flags: CGEventFlags = []) {
        code = CGKeyCode(key)
        modifiers = flags
    }
    static func stroke(_ action: PadAction, send: SendKey) -> KeyStroke? {
        switch action {
        case .send:
            return KeyStroke(kVK_Return, send == .command ? .maskCommand : (send == .control ? .maskControl : []))
        case .lineBreak: return KeyStroke(kVK_Return, .maskShift)
        case .delete: return KeyStroke(kVK_Delete)
        case .cancel: return KeyStroke(kVK_Escape)
        case .undo: return KeyStroke(kVK_ANSI_Z, .maskCommand)
        case .redo: return KeyStroke(kVK_ANSI_Z, [.maskCommand, .maskShift])
        case .left: return KeyStroke(kVK_LeftArrow)
        case .right: return KeyStroke(kVK_RightArrow)
        case .up: return KeyStroke(kVK_UpArrow)
        case .down: return KeyStroke(kVK_DownArrow)
        case .selectAll: return KeyStroke(kVK_ANSI_A, .maskCommand)
        case .copy: return KeyStroke(kVK_ANSI_C, .maskCommand)
        case .paste: return KeyStroke(kVK_ANSI_V, .maskCommand)
        case .home: return KeyStroke(kVK_LeftArrow, .maskCommand)
        case .end: return KeyStroke(kVK_RightArrow, .maskCommand)
        case .newChat: return KeyStroke(kVK_ANSI_N, .maskCommand)
        default: return nil
        }
    }
    @discardableResult func post(to pid: pid_t) -> Bool {
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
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

// A paste is one undoable edit, including with Chinese input methods. Never overwrite a subsequent user copy.
final class TextInsertion {
    private var saved: [NSPasteboardItem] = []
    private var change: Int?
    private let board: NSPasteboard
    init(_ board: NSPasteboard = .general) { self.board = board }

    func stage(_ text: String) -> Bool {
        restore()
        let before = board.changeCount
        var snapshots: [NSPasteboardItem] = []
        var remaining = 8 * 1024 * 1024
        for item in board.pasteboardItems ?? [] {
            let snapshot = NSPasteboardItem()
            for type in item.types {
                guard !type.rawValue.contains("ConcealedType"),
                    let data = item.data(forType: type), data.count <= remaining,
                    snapshot.setData(data, forType: type)
                else { return false }
                remaining -= data.count
            }
            snapshots.append(snapshot)
        }
        guard before == board.changeCount else { return false }
        saved = snapshots
        board.prepareForNewContents(with: .currentHostOnly)
        let content = NSPasteboardItem()
        content.setString(text, forType: .string)
        content.setData(Data(), forType: .init("org.nspasteboard.TransientType"))
        let ok = board.writeObjects([content])
        change = board.changeCount
        if !ok { restore() }
        return ok
    }
    func restore() {
        guard let change else { return }
        if board.changeCount == change {
            board.prepareForNewContents(with: .currentHostOnly)
            if !saved.isEmpty { board.writeObjects(saved) }
        }
        self.change = nil
        saved.removeAll()
    }
    func insert(_ text: String, at target: FocusTarget, strict: Bool) -> Bool {
        guard stage(text) else { return false }
        guard target.matches(.capture(pid: target.pid, strict: strict)),
            board.changeCount == change,
            KeyStroke(kVK_ANSI_V, .maskCommand).post(to: target.pid)
        else {
            restore()
            return false
        }
        let changeAtPaste = change
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) { [weak self] in
            if self?.change == changeAtPaste { self?.restore() }
        }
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
