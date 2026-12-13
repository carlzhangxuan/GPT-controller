import Foundation

enum PadKey: String, Codable, CaseIterable, Identifiable {
    case r2, cross, circle, square, triangle, l1, l2, r1, touch, up, down, left, right, l3, r3, create, options
    var id: String { rawValue }
    var name: String {
        switch self {
        case .r2: return "R2"
        case .cross: return "×"
        case .circle: return "○"
        case .square: return "□"
        case .triangle: return "△"
        case .l1: return "L1"
        case .l2: return "L2"
        case .r1: return "R1"
        case .touch: return "Touchpad"
        case .up: return "↑"
        case .down: return "↓"
        case .left: return "←"
        case .right: return "→"
        case .l3: return "L3"
        case .r3: return "R3"
        case .create: return "Create"
        case .options: return "Options"
        }
    }
    var defaultAction: PadAction {
        switch self {
        case .r2: return .talk
        case .cross: return .send
        case .circle: return .cancel
        case .square: return .delete
        case .triangle: return .lineBreak
        case .l1: return .undo
        case .l2: return .pointer
        case .r1: return .click
        case .touch: return .open
        case .up: return .up
        case .down: return .down
        case .left: return .left
        case .right: return .right
        case .l3, .r3, .create, .options: return .none
        }
    }
}

enum PadAction: String, Codable, CaseIterable, Identifiable {
    case none, talk, send, cancel, lineBreak, delete, undo, redo, pointer, click, open
    case up, down, left, right, selectAll, copy, paste, home, end, newChat
    var id: String { rawValue }
    var name: String {
        switch self {
        case .none: return "Unassigned"
        case .talk: return "Hold to talk"
        case .send: return "Send"
        case .cancel: return "Cancel / Esc"
        case .lineBreak: return "New line"
        case .delete: return "Backspace"
        case .undo: return "Undo"
        case .redo: return "Redo"
        case .pointer: return "Hold for pointer"
        case .click: return "Left click"
        case .open: return "Hold to open GPT"
        case .up: return "Cursor up"
        case .down: return "Cursor down"
        case .left: return "Cursor left"
        case .right: return "Cursor right"
        case .selectAll: return "Select all"
        case .copy: return "Copy"
        case .paste: return "Paste"
        case .home: return "Start of line"
        case .end: return "End of line"
        case .newChat: return "New chat ⌘N"
        }
    }
}

enum SendKey: String, Codable, CaseIterable {
    case enter = "Return"
    case command = "⌘ Return"
    case control = "⌃ Return"
}
struct Preferences: Equatable, Codable {
    static let mainApp = "com.openai.codex"
    static let classicApp = "com.openai.chat"
    static let apps = [mainApp, classicApp]
    static func appName(_ id: String) -> String {
        id == classicApp ? "ChatGPT Classic" : "ChatGPT"
    }
    var enabled = true
    var language = "en-US"
    var offline = true
    var sendKey = SendKey.enter
    var openApp = mainApp
    var allowBoth = true
    var checkFocus = true
    var pointerSpeed = 920.0
    var deadZone = 0.19
    var invertScroll = false
    var bindings: [String: PadAction] = [:]
    subscript(_ key: PadKey) -> PadAction {
        get { bindings[key.rawValue] ?? key.defaultAction }
        set { bindings[key.rawValue] = newValue }
    }
    func key(_ action: PadAction) -> String? {
        PadKey.allCases.first { self[$0] == action }?.name
    }
    func permits(_ bundle: String?) -> Bool {
        guard enabled, let bundle, Self.apps.contains(bundle) else { return false }
        return allowBoth || openApp == bundle
    }
    static let storeKey = "SenseControl.Preferences.v1"
    static func load() -> Preferences {
        guard let data = UserDefaults.standard.data(forKey: storeKey),
            let value = try? JSONDecoder().decode(Self.self, from: data)
        else { return Preferences() }
        return value
    }
    func save() {
        if let data = try? JSONEncoder().encode(self) { UserDefaults.standard.set(data, forKey: Self.storeKey) }
    }
}

// Remember the action at press time, so a remap never turns a release into a different action.
struct PressTracker {
    private(set) var held = [PadKey: PadAction]()
    mutating func change(_ key: PadKey, value: Float, prefs: Preferences) -> (PadAction, Bool)? {
        let trigger = key == .l2 || key == .r2
        if let action = held[key] {
            guard value <= (trigger ? 0.16 : 0.4) else { return nil }
            held[key] = nil
            return (action, false)
        }
        guard value >= (trigger ? 0.38 : 0.5) else { return nil }
        let action = prefs[key]
        held[key] = action
        return (action, true)
    }
}

struct Stick {
    var x = 0.0, y = 0.0
    func velocity(deadZone: Double, speed: Double) -> Stick {
        let r = hypot(x, y)
        guard r.isFinite, r > deadZone, r > 0, deadZone < 1 else { return Stick() }
        let amplitude = (min(r, 1) - deadZone) / (1 - deadZone)
        let factor = (0.12 * amplitude + 0.88 * amplitude * amplitude) * speed / r
        return Stick(x: x * factor, y: y * factor)
    }
}

enum VoicePhase: String {
    case idle = "Ready"
    case listening = "Listening"
    case finishing = "Transcribing"
}
struct VoiceGate {
    private(set) var phase = VoicePhase.idle
    private(set) var owner: PadKey?
    private(set) var generation = 0
    private var nextSend = 0.0
    mutating func start(_ key: PadKey?) -> Int? {
        guard phase == .idle else { return nil }
        generation += 1
        phase = .listening
        owner = key
        return generation
    }
    mutating func release(_ key: PadKey?) -> Bool {
        guard phase == .listening, key == owner else { return false }
        phase = .finishing
        return true
    }
    func active(_ token: Int) -> Bool { generation == token && phase != .idle }
    mutating func reset() {
        phase = .idle
        owner = nil
    }
    mutating func lockAfterPaste(now: Double) { nextSend = now + 0.45 }
    mutating func allowSend(now: Double) -> Bool {
        guard phase == .idle, now >= nextSend else { return false }
        nextSend = now + 0.65
        return true
    }
}
