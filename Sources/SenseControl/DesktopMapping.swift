import AppKit
import ControllerCore

// Desktop bindings are local to this Mac. Imported controller profiles may change
// outgoing shortcuts, but must never register new mouse buttons or hotkeys.
enum ChatInput: Equatable {
    case pad(PadKey)
    case desktop(DesktopTrigger)

    var padKey: PadKey? {
        if case let .pad(key) = self { return key }
        return nil
    }
}

extension DesktopTrigger {
    static let actions: [PadAction] = [.none, .talk, .send, .steer, .cancel, .lineBreak, .newChat,
        .undo, .redo, .copy, .paste, .selectAll, .delete, .left, .right, .up, .down, .home, .end]
    static let mouseButtons = [2, 3, 4]
    static let keyCodes: [UInt16] = Shortcut.names.keys.sorted {
        let lhs = Shortcut.names[$0]!, rhs = Shortcut.names[$1]!
        func group(_ name: String) -> Int {
            if name.count == 1 && name.first?.isLetter == true { return 0 }
            if name.first?.isNumber == true { return 1 }
            return name.first == "F" && name.last?.isNumber == true ? 2 : 3
        }
        if group(lhs) != group(rhs) { return group(lhs) < group(rhs) }
        return lhs.localizedStandardCompare(rhs) == .orderedAscending
    }

    var title: String {
        switch self {
        case .key(let code): return "⌃⌥" + (Shortcut.names[code] ?? "—")
        case .mouse(let number):
            switch number {
            case 2: return "Middle click"
            case 3: return "Back · Button 4"
            case 4: return "Forward · Button 5"
            default: return "Mouse button"
            }
        }
    }

    var id: String {
        switch self {
        case .key(let code): return "key.\(code)"
        case .mouse(let number): return "mouse.\(number)"
        }
    }
}

extension Preferences {
    func desktopAction(_ input: DesktopTrigger) -> PadAction {
        guard application == .chatGPT, let action = desktopBindings?[input.id],
            DesktopTrigger.actions.contains(action) else { return .none }
        return action
    }

    mutating func assign(_ action: PadAction, to input: DesktopTrigger) {
        guard application == .chatGPT, DesktopTrigger.actions.contains(action) else { return }
        var map = desktopBindings ?? [:]
        map[input.id] = action == .none ? nil : action
        desktopBindings = map.isEmpty ? nil : map
    }

    mutating func restoreDesktop(mouse: Bool) {
        guard application == .chatGPT else { return }
        let remaining = desktopBindings?.filter { !$0.key.hasPrefix(mouse ? "mouse." : "key.") }
        desktopBindings = remaining?.isEmpty == true ? nil : remaining
    }
}

struct DesktopPlan: Equatable {
    var keys = Set<UInt16>()
    var mouse = Set<Int>()
    var conflicts = Set<DesktopTrigger>()
    var empty: Bool { keys.isEmpty && mouse.isEmpty }

    init() {}

    init(prefs: Preferences, keymap: ChatKeymap, keyboardPresent: Bool, mousePresent: Bool) {
        guard prefs.enabled, prefs.application == .chatGPT, prefs.desktopBindings?.isEmpty == false else { return }
        if mousePresent {
            mouse = Set(DesktopTrigger.mouseButtons.filter { prefs.desktopAction(.mouse($0)) != .none })
        }
        if keyboardPresent {
            // Reserve every outgoing ChatGPT combination, including custom profile
            // shortcuts, so a generated keystroke can never trigger a second action.
            let reserved = Set(PadAction.allCases.flatMap { action -> [UInt16] in
                [keymap, ChatKeymap()].compactMap { map in
                    guard let stroke = map.shortcut(action, prefs)?.stroke,
                        stroke.modifiers == [.maskControl, .maskAlternate] else { return nil }
                    return stroke.code
                }
            })
            for code in DesktopTrigger.keyCodes where prefs.desktopAction(.key(code)) != .none {
                if reserved.contains(code) { conflicts.insert(.key(code)) }
                else { keys.insert(code) }
            }
        }
    }
}
