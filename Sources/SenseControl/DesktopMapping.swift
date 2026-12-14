import AppKit
import Carbon.HIToolbox
import ControllerCore

// Desktop bindings are local to this Mac. Imported controller profiles may change
// outgoing shortcuts, but must never register new mouse buttons or hotkeys.
enum ChatInput: Equatable {
    case pad(PadKey)
    case desktop(DesktopTrigger)

    var name: String {
        switch self {
        case .pad(let key): return key.name
        case .desktop(let trigger): return trigger.title
        }
    }

    var padKey: PadKey? {
        if case let .pad(key) = self { return key }
        return nil
    }
}

extension DesktopTrigger {
    static let actions: [PadAction] = [.none, .talk, .send, .steer, .cancel, .lineBreak, .newChat,
        .undo, .redo, .copy, .paste, .selectAll, .delete, .left, .right, .up, .down, .home, .end]
    static let mouseButtons = [2, 3, 4]
    static let boltButtons = [5, 6]
    static let keyCodes = generalKeyCodes.filter { Shortcut.names[$0] != nil }
    static let generalKeyCodes: [UInt16] = Shortcut.generalNames.keys.sorted {
        let lhs = Shortcut.generalNames[$0]!, rhs = Shortcut.generalNames[$1]!
        func group(_ name: String) -> Int {
            if name.count == 1 && name.first?.isLetter == true { return 0 }
            if name.first?.isNumber == true { return 1 }
            return name.first == "F" && name.last?.isNumber == true ? 2 : 3
        }
        if group(lhs) != group(rhs) { return group(lhs) < group(rhs) }
        return lhs.localizedStandardCompare(rhs) == .orderedAscending
    }

    var supported: Bool {
        switch self {
        case .mouse(let button): return Self.mouseButtons.contains(button) || Self.boltButtons.contains(button)
        case .key(let code): return Shortcut.generalNames[code] != nil
        }
    }

    var title: String {
        switch self {
        case .key(let code): return "⌃⌥" + (Shortcut.generalNames[code] ?? "—")
        case .mouse(let number):
            switch number {
            case 2: return "Middle click"
            case 3: return "Back · Button 4"
            case 4: return "Forward · Button 5"
            case 5: return "Haptic Sense"
            case 6: return "Gesture button"
            default: return "Mouse button"
            }
        }
    }

    var id: String {
        switch self {
        case .key(let code): return "key.\(code)"
        case .mouse(5): return "mouse.mx4.haptic"
        case .mouse(6): return "mouse.mx4.gesture"
        case .mouse(let number): return "mouse.\(number)"
        }
    }
}

extension ApplicationProfile {
    var desktopActions: [PadAction] {
        switch self {
        case .chatGPT: return DesktopTrigger.actions
        case .googleMeet: return [.none, .meetMic, .meetHoldMic, .meetCamera, .meetHoldCamera, .meetCheck, .meetJoin]
        case .voiceInput: return [.none, .talk, .send, .up, .down, .left, .right]
        case .appleMusic: return actions.filter { $0 != .musicOpen }
        }
    }
}

extension Preferences {
    private static let musicDesktopDefaults: [String: PadAction] = [
        DesktopTrigger.key(UInt16(kVK_Space)).id: .musicPlayPause,
        DesktopTrigger.key(UInt16(kVK_LeftArrow)).id: .musicPrevious,
        DesktopTrigger.key(UInt16(kVK_RightArrow)).id: .musicNext,
        DesktopTrigger.key(UInt16(kVK_UpArrow)).id: .musicVolumeUp,
        DesktopTrigger.key(UInt16(kVK_DownArrow)).id: .musicVolumeDown,
        DesktopTrigger.mouse(2).id: .musicPlayPause,
        DesktopTrigger.mouse(3).id: .musicPrevious,
        DesktopTrigger.mouse(4).id: .musicNext,
    ]

    var activeDesktopBindings: [String: PadAction]? {
        get {
            switch application {
            case .chatGPT: return desktopBindings
            case .googleMeet: return meetDesktopBindings
            case .voiceInput: return generalDesktopBindings
            case .appleMusic:
                let map = musicDesktopBindings ?? Self.musicDesktopDefaults
                return map.isEmpty ? nil : map
            }
        }
        set {
            let value = newValue?.isEmpty == false ? newValue : nil
            switch application {
            case .chatGPT: desktopBindings = value
            case .googleMeet: meetDesktopBindings = value
            case .voiceInput: generalDesktopBindings = value
            case .appleMusic:
                // Missing means built-in. Persist an empty map when the last
                // binding is cleared so relaunch never reclaims that input.
                musicDesktopBindings = newValue == Self.musicDesktopDefaults ? nil : newValue
            }
        }
    }

    func action(for source: ChatInput) -> PadAction {
        switch source {
        case .pad(let key): return self[key]
        case .desktop(let trigger): return desktopAction(trigger)
        }
    }

    func desktopAction(_ input: DesktopTrigger) -> PadAction {
        if generalAction(for: .desktop(input)) != nil { return .generalAction }
        guard input.supported, let action = activeDesktopBindings?[input.id],
            application.desktopActions.contains(action) else { return .none }
        return action
    }

    mutating func assign(_ action: PadAction, to input: DesktopTrigger) {
        guard input.supported, application.desktopActions.contains(action) else { return }
        if application == .voiceInput { clearGeneral(.desktop(input)) }
        var map = activeDesktopBindings ?? [:]
        map[input.id] = action == .none ? nil : action
        activeDesktopBindings = map
    }

    mutating func restoreDesktop(mouse: Bool) {
        let prefix = mouse ? "mouse." : "key."
        if application == .voiceInput {
            clearGeneral(prefix: prefix)
            if !mouse { generalHotkeys = nil }
        }
        var map = activeDesktopBindings?.filter { !$0.key.hasPrefix(prefix) } ?? [:]
        if application == .appleMusic {
            for (id, action) in Self.musicDesktopDefaults where id.hasPrefix(prefix) { map[id] = action }
        }
        activeDesktopBindings = map
    }
}

// Rebuild registrations on a profile or meeting change even if the new
// target has the same PID and uses the same physical buttons.
struct DesktopTarget: Equatable {
    let profile: ApplicationProfile
    let pid: pid_t
    let room: MeetTabIdentity?
    var generalOnly = false

    static func resolve(prefs: Preferences, pid: pid_t, bundle: String?, ownPID: pid_t,
        link: MeetLink, secure: Bool, editable: Bool) -> Self? {
        guard prefs.enabled, prefs.hasDesktopInputs,
            pid > 0, pid != ownPID, !secure else { return nil }
        switch prefs.application {
        case .chatGPT:
            guard prefs.permits(bundle) else { return nil }
        case .googleMeet:
            guard bundle == ChromeMeet.bundle, let current = link.current, current.stage != .unavailable,
                current.identity.pid == pid, current.identity == link.bound,
                current.identity.matches(link.bound) else { return nil }
            return Self(profile: .googleMeet, pid: pid, room: current.identity)
        case .voiceInput:
            guard editable || prefs.hasGeneralDesktop else { return nil }
            return Self(profile: .voiceInput, pid: pid, room: nil, generalOnly: !editable)
        case .appleMusic:
            guard bundle == AppleMusic.bundle, !editable else { return nil }
        }
        return Self(profile: prefs.application, pid: pid, room: nil)
    }
}

struct DesktopPlan: Equatable {
    var keys = Set<UInt16>()
    var modifiers: [UInt16: CGEventFlags] = [:]
    var mouse = Set<Int>()
    var direct = Set<Int>()
    var master: DesktopHID?
    var conflicts = Set<DesktopTrigger>()
    var empty: Bool { keys.isEmpty && mouse.isEmpty && direct.isEmpty }

    init() {}

    init(prefs: Preferences, keymap: ChatKeymap, keyboardPresent: Bool, mousePresent: Bool, mice: [DesktopHID] = [], generalOnly: Bool = false) {
        guard prefs.enabled, prefs.hasDesktopInputs else { return }
        func mapped(_ trigger: DesktopTrigger) -> Bool {
            let action = prefs.desktopAction(trigger)
            return generalOnly ? action == .generalAction : action != .none
        }
        if mousePresent {
            mouse = Set(DesktopTrigger.mouseButtons.filter { mapped(.mouse($0)) })
            let extra = DesktopTrigger.boltButtons.filter { mapped(.mouse($0)) }
            let candidates = mice.filter { MasterSlot($0) != nil }
            // Back/Forward can be delivered as Bolt notifications instead of
            // standard mouse events. Only switch sources for a single mouse.
            let sides = mice.count == 1 ? mouse.intersection([3, 4]) : []
            if (!extra.isEmpty || !sides.isEmpty) && candidates.count == 1 {
                direct = Set(extra).union(sides)
                master = candidates.first
            }
        }
        if keyboardPresent {
            // Reserve every outgoing ChatGPT combination, including custom profile
            // shortcuts, so a generated keystroke can never trigger a second action.
            let reserved = Set((prefs.application == .chatGPT ? PadAction.allCases : []).flatMap { action -> [UInt16] in
                [keymap, ChatKeymap()].compactMap { map in
                    guard let stroke = map.shortcut(action, prefs)?.stroke,
                        stroke.modifiers == [.maskControl, .maskAlternate] else { return nil }
                    return stroke.code
                }
            }).union(prefs.generalOutputs)
            let codes = prefs.application == .voiceInput ? DesktopTrigger.generalKeyCodes : DesktopTrigger.keyCodes
            for code in codes where mapped(.key(code)) {
                if reserved.contains(code) { conflicts.insert(.key(code)) }
                else {
                    keys.insert(code)
                    if prefs.application == .voiceInput { modifiers[code] = prefs.generalModifiers(code) }
                }
            }
        }
    }
}
