import AppKit
import Carbon.HIToolbox
import ControllerCore

// Local only. Imported JSON remains a fixed, non-executable list of buttons.
struct GeneralStep: Codable, Equatable {
    var shortcut: Shortcut
    var delayMS: Int
}

enum GeneralAction: Codable, Equatable {
    case preset(GeneralPreset)
    case shortcut(Shortcut)
    case sequence([GeneralStep])
    case application(String)
    case script(GeneralScript)

    var steps: [GeneralStep] {
        switch self {
        case .preset(let item): return [GeneralStep(shortcut: item.shortcut, delayMS: 0)]
        case .shortcut(let key): return [GeneralStep(shortcut: key, delayMS: 0)]
        case .sequence(let items): return items
        default: return []
        }
    }
    var shortcuts: [Shortcut] { steps.map(\.shortcut) }
    var isValid: Bool {
        switch self {
        case .application(let path):
            return path.hasPrefix("/") && path.lowercased().hasSuffix(".app") && !path.utf8.contains(0)
        case .script(let script): return script.isValid
        default:
            let allowed: CGEventFlags = [.maskControl, .maskAlternate, .maskShift, .maskCommand]
            return (1...12).contains(steps.count) && steps.allSatisfy {
                (0...2000).contains($0.delayMS) && Shortcut.generalNames[$0.shortcut.code] != nil
                    && $0.shortcut.flags & ~allowed.rawValue == 0
            }
        }
    }
    var title: String {
        switch self {
        case .preset(let item): return item.title
        case .shortcut(let key): return key.title
        case .sequence(let items): return "Sequence · \(items.count) " + (items.count == 1 ? "step" : "steps")
        case .application(let path):
            return "Open " + URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
        case .script(let file): return URL(fileURLWithPath: file.path).lastPathComponent
        }
    }
    var detail: String {
        switch self {
        case .preset(let item): return item.shortcut.title
        case .shortcut: return "Shortcut"
        case .sequence: return shortcuts.map(\.title).joined(separator: " → ")
        case .application: return "App"
        case .script: return "Script"
        }
    }
    var searchTerms: [String] {
        var terms = [title, detail] + shortcuts.flatMap { [$0.title, $0.text] }
        if case .preset(let preset) = self { terms.append(preset.category.rawValue) }
        if case .sequence = self { terms.append("macro") }
        return terms
    }
}

extension ChatInput: Identifiable {
    var id: String {
        switch self {
        case .pad(let key): return "pad." + key.rawValue
        case .desktop(let trigger): return trigger.id
        }
    }
}

extension Preferences {
    func generalAction(for source: ChatInput) -> GeneralAction? {
        guard application == .voiceInput, let mapped = generalBindings?[source.id], mapped.isValid else { return nil }
        if case .desktop(let trigger) = source, !trigger.supported { return nil }
        return mapped
    }

    mutating func assignGeneral(_ value: GeneralAction, to source: ChatInput) {
        guard application == .voiceInput, value.isValid else { return }
        switch source {
        case .pad(let key):
            guard !globalShortcuts.reserves(key) else { return }
            self[key] = .none
        case .desktop(let trigger):
            guard trigger.supported else { return }
            assign(.none, to: trigger)
        }
        if generalBindings == nil { generalBindings = [:] }
        generalBindings?[source.id] = value
    }

    mutating func clearGeneral(_ source: ChatInput) {
        generalBindings?[source.id] = nil
        if generalBindings?.isEmpty == true { generalBindings = nil }
    }

    mutating func clearGeneral(prefix: String) {
        generalBindings = generalBindings?.filter { !$0.key.hasPrefix(prefix) }
        if generalBindings?.isEmpty == true { generalBindings = nil }
    }

    var hasGeneralDesktop: Bool {
        application == .voiceInput && generalBindings?.contains {
            ($0.key.hasPrefix("key.") || $0.key.hasPrefix("mouse.")) && $0.value.isValid
        } == true
    }

    var hasDesktopInputs: Bool { activeDesktopBindings?.isEmpty == false || hasGeneralDesktop }

    // Never register a generated chord as a trigger. Carbon
    // can consume it before the foreground process sees the synthetic event.
    var generalOutputs: Set<UInt16> {
        guard application == .voiceInput, let generalBindings else { return [] }
        var codes = Set<UInt16>()
        let hidden = Set([globalShortcuts.wheel, globalShortcuts.openPanel].compactMap { $0 }.map { ChatInput.pad($0).id })
        for (source, action) in generalBindings where !hidden.contains(source) && action.isValid {
            for key in action.shortcuts where key.stroke.modifiers == generalModifiers(key.code) {
                codes.insert(key.code)
            }
        }
        return codes
    }
}

enum GeneralTemplate: String, CaseIterable, Identifiable {
    case copyLine = "Copy current line"
    case findSelection = "Find selected text"
    case copyAddress = "Copy browser address"
    case codeShortcuts = "VS Code · Keyboard shortcuts"

    var id: String { rawValue }
    var steps: [GeneralStep] {
        let keys: [Shortcut]
        switch self {
        case .copyLine: keys = [GeneralPreset.lineStart.shortcut, GeneralPreset.selectLineEnd.shortcut, GeneralPreset.copy.shortcut]
        case .findSelection: keys = [GeneralPreset.copy.shortcut, GeneralPreset.find.shortcut, GeneralPreset.paste.shortcut]
        case .copyAddress: keys = [GeneralPreset.addressBar.shortcut, GeneralPreset.copy.shortcut, GeneralPreset.escape.shortcut]
        case .codeShortcuts: keys = [Shortcut(KeyStroke(kVK_ANSI_K, .maskCommand)), GeneralPreset.save.shortcut]
        }
        return keys.enumerated().map { index, key in
            GeneralStep(shortcut: key, delayMS: index == 0 ? 0 : (self == .findSelection && index == 2 ? 250 : 100))
        }
    }
}
