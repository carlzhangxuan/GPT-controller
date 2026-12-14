import AppKit
import Carbon.HIToolbox
import ControllerCore

struct Shortcut: Codable, Equatable {
    let code: CGKeyCode
    let flags: UInt64
    static let names: [CGKeyCode: String] = [
        0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X", 8: "C", 9: "V", 11: "B", 12: "Q",
        13: "W",
        14: "E", 15: "R", 16: "Y", 17: "T", 18: "1", 19: "2", 20: "3", 21: "4", 22: "6", 23: "5", 24: "=",
        25: "9", 26: "7",
        27: "-", 28: "8", 29: "0", 30: "]", 31: "O", 32: "U", 33: "[", 34: "I", 35: "P", 36: "Return",
        37: "L",
        38: "J",
        39: "'", 40: "K", 41: ";", 42: "\\", 43: ",", 44: "/", 45: "N", 46: "M", 47: ".", 48: "Tab",
        49: "Space",
        50: "`",
        51: "Delete", 53: "Esc", 96: "F5", 97: "F6", 98: "F7", 99: "F3", 100: "F8", 101: "F9", 103: "F11",
        109: "F10",
        111: "F12", 115: "Home", 116: "PageUp", 117: "Del", 118: "F4", 119: "End", 120: "F2", 121: "PageDown",
        122: "F1", 123: "←", 124: "→", 125: "↓", 126: "↑",
    ]
    // Full-size boards and extended function rows are available in General Input.
    // Keep profile parsing and the compact ANSI artwork on their original table.
    static let generalNames: [CGKeyCode: String] = names.merging([
        105: "F13", 107: "F14", 113: "F15", 106: "F16", 64: "F17", 79: "F18", 80: "F19", 90: "F20",
        65: "Keypad .", 67: "Keypad *", 69: "Keypad Plus", 71: "Keypad Clear", 75: "Keypad /",
        76: "Keypad Enter", 78: "Keypad -", 81: "Keypad =", 82: "Keypad 0", 83: "Keypad 1",
        84: "Keypad 2", 85: "Keypad 3", 86: "Keypad 4", 87: "Keypad 5", 88: "Keypad 6",
        89: "Keypad 7", 91: "Keypad 8", 92: "Keypad 9", 10: "ISO §",
        114: "Help / Insert",
    ]) { existing, _ in existing }

    init(_ stroke: KeyStroke) {
        code = stroke.code
        flags = stroke.modifiers.rawValue
    }
    init?(accelerator: String) {
        let parts = accelerator.lowercased().split(separator: "+").map {
            $0.trimmingCharacters(in: .whitespaces)
        }
        guard let last = parts.last else { return nil }
        let aliases = [
            "enter": "return", "escape": "esc", "backspace": "delete", "up": "↑", "down": "↓", "left": "←",
            "right": "→",
        ]
        let key = aliases[last] ?? last
        guard let code = Self.names.first(where: { $0.value.lowercased() == key })?.key else { return nil }
        var m: CGEventFlags = []
        for part in parts.dropLast() {
            switch part {
            case "cmdorctrl", "commandorcontrol", "cmd", "command", "meta", "super": m.insert(.maskCommand)
            case "ctrl", "control": m.insert(.maskControl)
            case "opt", "option", "alt": m.insert(.maskAlternate)
            case "shift": m.insert(.maskShift)
            default: return nil
            }
        }
        self.init(KeyStroke(Int(code), m))
    }
    var stroke: KeyStroke { KeyStroke(Int(code), CGEventFlags(rawValue: flags)) }
    var title: String { display(symbols: true) }
    var text: String { display(symbols: false) }
    private func display(symbols: Bool) -> String {
        var name = ""
        let mods = stroke.modifiers
        if mods.contains(.maskControl) { name += symbols ? "⌃" : "Ctrl+" }
        if mods.contains(.maskAlternate) { name += symbols ? "⌥" : "Option+" }
        if mods.contains(.maskCommand) && !symbols { name += "Cmd+" }
        if mods.contains(.maskShift) { name += symbols ? "⇧" : "Shift+" }
        if mods.contains(.maskCommand) && symbols { name += "⌘" }
        return name + (Self.generalNames[code] ?? "?")
    }
    func valid(for action: PadAction) -> Bool {
        guard Self.names[code] != nil else { return false }
        if action == .talk || action.isPicker {
            guard code != kVK_Return, code != kVK_Escape, code != kVK_ANSI_KeypadEnter else { return false }
            let special = !stroke.modifiers.intersection([.maskControl, .maskCommand, .maskAlternate]).isEmpty
            return special || Self.functionKeys.contains(code)
        }
        return true
    }
    private static let functionKeys: Set<CGKeyCode> = [
        96, 97, 98, 99, 100, 101, 103, 109, 111, 118, 120, 122,
    ]
}

struct ChatKeymap {
    var overrides: [PadAction: Shortcut] = [:]
    var unavailable = Set<PadAction>()
    var readError = false
    func canPressDraftSend(_ prefs: Preferences) -> Bool {
        prefs.application == .chatGPT && !readError && prefs.sendKey == .enter
            && prefs.shortcutOverrides?[PadAction.send.rawValue] == nil
            && overrides[.send] == nil && !unavailable.contains(.send)
            && prefs.profile.shortcut(.send) == Shortcut(KeyStroke(kVK_Return))
    }
    static func load(profile: MappingProfile = .builtIn) -> ChatKeymap {
        let fm = FileManager.default
        let home =
            ProcessInfo.processInfo.environment["CODEX_HOME"].map { URL(fileURLWithPath: $0) }
            ?? fm.homeDirectoryForCurrentUser.appendingPathComponent(".codex")
        let file = home.appendingPathComponent("keybindings.json")
        guard fm.fileExists(atPath: file.path) else { return ChatKeymap() }
        guard let data = try? Data(contentsOf: file) else { return ChatKeymap(readError: true) }
        return parse(data, profile: profile)
    }
    static func parse(_ data: Data, profile: MappingProfile = .builtIn) -> ChatKeymap {
        guard let rows = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] else {
            return ChatKeymap(readError: true)
        }
        var result = ChatKeymap()
        for row in rows {
            guard let id = row["command"] as? String, let action = profile.commands[id],
                result.overrides[action] == nil
            else { continue }
            if let key = row["key"] as? String, let binding = Shortcut(accelerator: key),
                binding.valid(for: action)
            {
                result.overrides[action] = binding
                result.unavailable.remove(action)
            } else {
                result.unavailable.insert(action)
            }
        }
        return result
    }
    func shortcut(_ action: PadAction, _ prefs: Preferences) -> Shortcut? {
        guard prefs.application == .chatGPT, action.usesShortcut else { return nil }
        if let custom = prefs.shortcutOverrides?[action.rawValue] { return custom }
        if action == .send && prefs.sendKey != .enter {
            return Shortcut(KeyStroke(kVK_Return, prefs.sendKey == .command ? .maskCommand : .maskControl))
        }
        if unavailable.contains(action) { return nil }
        if let saved = overrides[action] { return saved }
        return prefs.profile.shortcut(action)
    }
    func source(_ action: PadAction, _ prefs: Preferences) -> String {
        if prefs.shortcutOverrides?[action.rawValue] != nil || (action == .send && prefs.sendKey != .enter) {
            return "Custom"
        }
        if unavailable.contains(action) { return "Unavailable" }
        return overrides[action] == nil ? (prefs.importedProfile == nil ? "Default" : "Profile") : "Detected"
    }
    func matches(_ query: String, key: PadKey, prefs: Preferences) -> Bool {
        let action = prefs.activeAction(for: key)
        let shortcut = action.musicShortcut ?? shortcut(action == .modelLayer ? .effortPicker : action, prefs)
        let aliases: [PadAction: String] = prefs.application == .voiceInput ? [
            .talk: "Apple voice input speech recognition mic microphone talk dictate dictation",
            .send: "submit enter return ↩",
            .up: "dpad d-pad arrow ↑ previous command history",
            .down: "dpad d-pad arrow ↓ next command history",
            .left: "dpad d-pad arrow ← back",
            .right: "dpad d-pad arrow → forward suggestion",
        ] : [
            .talk: "GPT voice mic microphone speech talk dictate dictation",
            .steer: "queue queued message steer",
            .send: prefs.holdSendMilliseconds > 0 ? "submit enter hold steer queue" : "submit enter",
            .cancel: "cancel escape", .lineBreak: "newline linebreak",
            .pointer: "mouse stick scroll", .delete: "erase", .open: "launch",
            .modelLayer: "model models reasoning effort power dpad d-pad arrows left stick joystick",
            .modelPicker: "model recent models", .effortPicker: "reasoning effort power",
            .meetMic: "microphone audio mute unmute preview in call", .meetCamera: "camera cam video preview in call",
            .meetHoldMic: "microphone audio mute unmute temporary push to talk preview in call",
            .meetHoldCamera: "camera cam video temporary push preview in call",
            .meetCheck: "test microphone level sound audio settings preview in call",
            .meetJoin: "join now ask to join enter hold",
            .musicPlayPause: "play pause resume space",
            .musicPrevious: "previous song back left", .musicNext: "next song skip right",
            .musicSeekBack: "rewind seek back option command left",
            .musicSeekForward: "fast forward skip ahead option command right",
            .musicVolumeUp: "louder increase volume command up",
            .musicVolumeDown: "quieter decrease volume command down",
            .musicQueue: "up next queue", .musicNowPlaying: "now playing current track",
            .musicMiniPlayer: "mini player", .musicOpen: "open launch Apple Music",
            .musicStop: "stop command period",
        ]
        func normalize(_ value: String) -> String {
            value.lowercased().replacingOccurrences(of: "command", with: "cmd").replacingOccurrences(
                of: "control", with: "ctrl"
            )
            .filter { !$0.isWhitespace && $0 != "+" }
        }
        if let title = prefs.globalShortcuts.title(for: key) {
            let aliases: String
            if key == prefs.globalShortcuts.wheel {
                let stick = prefs.globalShortcuts.wheelStick
                let names = stick == .both ? "left stick right stick both sticks" : stick.rawValue + " stick"
                aliases = "hold switch profiles d-pad wheel stick " + names
            } else {
                aliases = "press show panel sense control"
            }
            let term = normalize(query)
            return term.isEmpty || [title, "global", aliases, key.name, key.rawValue, key == .cross ? "x" : ""]
                .contains { normalize($0).contains(term) }
        }
        var values = [
            key.rawValue, key.name, action.name, shortcut?.text ?? "", shortcut?.title ?? "",
            aliases[action] ?? "", key == .cross ? "x" : "",
        ]
        if let custom = prefs.generalAction(for: .pad(key)) { values += custom.searchTerms }
        if let shortcut = action.meetDevice?.shortcut { values += [shortcut.text, shortcut.title] }
        let term = normalize(query)
        let shortcutSymbols = Set("⌘⇧⌥⌃")
        if let shortcut, !Set(term).isDisjoint(with: shortcutSymbols),
            term.count == shortcut.title.count, Set(term) == Set(shortcut.title.lowercased())
        {
            return true
        }
        return term.isEmpty || values.contains { normalize($0).contains(term) }
    }
}

extension Preferences {
    mutating func moveDictation(to key: PadKey) {
        guard application.accepts(.talk), !globalShortcuts.reserves(key) else { return }
        let previous = self[key]
        guard previous != .talk else { return }
        if let old = PadKey.allCases.first(where: { activeAction(for: $0) == .talk }) {
            if let custom = generalAction(for: .pad(key)) { assignGeneral(custom, to: .pad(old)) }
            else { self[old] = previous }
        }
        self[key] = .talk
    }
    mutating func setShortcut(_ shortcut: Shortcut?, for action: PadAction) {
        guard application == .chatGPT, action.usesShortcut else { return }
        if action == .send { sendKey = .enter }
        var dict = shortcutOverrides ?? [:]
        dict[action.rawValue] = shortcut
        shortcutOverrides = dict.isEmpty ? nil : dict
    }
    mutating func restoreDefaults() {
        switch application {
        case .googleMeet: meetBindings = nil
        case .voiceInput:
            voiceBindings = nil
            clearGeneral(prefix: "pad.")
        case .appleMusic: musicBindings = nil
        case .chatGPT:
            bindings = [:]
            steerActivationOverride = nil
            holdSendOverride = nil
            shortcutOverrides = nil
            sendKey = .enter
        }
    }
}
