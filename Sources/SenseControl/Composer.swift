import AppKit

// Match complete button labels only. In particular, "Transcribe and send" must never be used to end a hold.
enum DictationButton: String, Hashable {
    case start, starting, stop, cancel, processing
    init?(label: String, profile: MappingProfile = .builtIn) {
        let name = label.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard
            let key = profile.dictationLabels.first(where: {
                $0.value.contains(where: { $0.lowercased() == name })
            })?.key
        else { return nil }
        self.init(rawValue: key)
    }
}

struct DictationPlan {
    enum Command: Equatable {
        case press(DictationButton)
        case shortcut, escape, none, unavailable
    }
    let buttons: Set<DictationButton>
    let supportsShortcut: Bool
    var busy: Bool { !buttons.isDisjoint(with: [.starting, .stop, .cancel, .processing]) }
    var begin: Command {
        if busy { return .none }
        if buttons.contains(.start) { return .press(.start) }
        return supportsShortcut ? .shortcut : .unavailable
    }
    func end(cancel: Bool) -> Command {
        if buttons.contains(.processing) { return .none }
        if cancel && buttons.contains(.cancel) { return .press(.cancel) }
        if !cancel && buttons.contains(.stop) { return .press(.stop) }
        // If ChatGPT has already returned to its idle button, do not toggle a new recording on.
        if buttons.contains(.start) && !busy { return .none }
        if cancel { return .escape }
        return supportsShortcut ? .shortcut : .unavailable
    }
}

// Sense control never opens a microphone. It operates the selected ChatGPT window's own dictation controls.
final class Composer {
    let app: NSRunningApplication
    let root: AXUIElement
    let window: AXUIElement?
    var answeringQuestion = false
    var answerField: AXUIElement?
    private var buttons: [DictationButton: AXUIElement] = [:]
    private let shortcut: Shortcut?
    private let mode: TriggerMode
    let profile: MappingProfile
    private let cancelKey: Shortcut?
    var isHold: Bool { mode == .hold }
    private var supportsShortcut: Bool { shortcut != nil }
    var pid: pid_t { app.processIdentifier }

    static func hasWindow(_ app: NSRunningApplication) -> Bool {
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 0.12)
        return element(root, kAXFocusedWindowAttribute) != nil
    }
    init(_ app: NSRunningApplication, prefs: Preferences, map: ChatKeymap) {
        profile = prefs.profile
        let mode = prefs.dictationMode(for: app.bundleIdentifier ?? prefs.openApp)
        let custom = prefs.shortcutOverrides?[PadAction.talk.rawValue]
        let voice = mode == .buttons ? custom : map.shortcut(.talk, prefs)
        let send = map.shortcut(.send, prefs)
        shortcut = voice == send ? nil : voice
        let cancel = map.shortcut(.cancel, prefs)
        cancelKey = (cancel == send || cancel == voice) ? nil : cancel
        self.mode = mode == .buttons && custom != nil ? .toggle : mode
        self.app = app
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 0.1)
        self.root = root
        // Electron may expose only a window until a client requests its accessibility tree.
        if app.bundleIdentifier == profile.primaryBundle {
            AXUIElementSetAttributeValue(root, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        }
        self.window = Self.element(root, kAXFocusedWindowAttribute)
    }

    static func read(_ node: AXUIElement, _ key: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(node, key as CFString, &value) == .success else { return nil }
        return value
    }
    static func element(_ node: AXUIElement, _ key: String) -> AXUIElement? {
        guard let result = read(node, key), CFGetTypeID(result) == AXUIElementGetTypeID() else { return nil }
        return (result as! AXUIElement)
    }
    private var sameWindow: Bool {
        guard let window, let current = Self.element(root, kAXFocusedWindowAttribute) else { return true }
        return CFEqual(window, current)
    }

    // Look at button labels near the editor first. Bound the search even for very long chat histories.
    // No text-field values, transcript content or clipboard data are read.
    func inspect() -> DictationPlan {
        buttons.removeAll()
        let until = ProcessInfo.processInfo.systemUptime + 0.085
        var visited = Set<AXUIElement>()
        func scan(_ node: AXUIElement, _ depth: Int) {
            guard depth > 0, visited.count < 220, ProcessInfo.processInfo.systemUptime < until,
                visited.insert(node).inserted
            else { return }
            let role = Self.read(node, kAXRoleAttribute) as? String
            if role == kAXButtonRole {
                for key in [kAXDescriptionAttribute, kAXTitleAttribute, kAXHelpAttribute] {
                    if let label = Self.read(node, key) as? String,
                        let kind = DictationButton(label: label, profile: profile)
                    {
                        buttons[kind] = node
                        return
                    }
                }
                return
            }
            if role == kAXStaticTextRole || role == kAXTextAreaRole || role == kAXTextFieldRole
                || role == kAXImageRole || role == "AXLink"
            {
                return
            }
            guard let children = Self.read(node, kAXChildrenAttribute) as? [AXUIElement] else { return }
            for child in children.reversed().prefix(100) {
                scan(child, depth - 1)
                if buttons[.stop] != nil && buttons[.cancel] != nil { break }
                if visited.count >= 220 || ProcessInfo.processInfo.systemUptime >= until { break }
            }
        }
        if sameWindow, var parent = Self.element(root, kAXFocusedUIElementAttribute) {
            for _ in 0..<6 {
                guard let next = Self.element(parent, kAXParentAttribute) else { break }
                parent = next
                scan(next, 10)
                if !buttons.isEmpty || ProcessInfo.processInfo.systemUptime >= until { break }
            }
        }
        if buttons.isEmpty, let window { scan(window, 28) }
        return DictationPlan(buttons: Set(buttons.keys), supportsShortcut: supportsShortcut)
    }

    private func perform(_ command: DictationPlan.Command, starting: Bool) -> Bool {
        guard !app.isTerminated, !starting || app.isActive else { return false }
        switch command {
        case .press(let kind):
            guard let element = buttons[kind] else { return false }
            let result = AXUIElementPerformAction(element, kAXPressAction as CFString)
            // A timeout can mean that the app handled the press. Never repeat an ambiguous toggle.
            if result == .success || result == .cannotComplete { return true }
            if kind == .cancel { return cancelKey?.stroke.postToProcess(pid) ?? false }
            guard supportsShortcut, sameWindow else { return false }
            return shortcut?.stroke.postToProcess(pid) ?? false
        case .shortcut:
            guard supportsShortcut, sameWindow else { return false }
            return shortcut?.stroke.postToProcess(pid) ?? false
        case .escape:
            guard sameWindow else { return false }
            return cancelKey?.stroke.postToProcess(pid) ?? false
        case .none: return !starting
        case .unavailable: return false
        }
    }
    func start() -> Bool {
        let state = inspect()
        if isHold {
            guard !state.busy, app.isActive, sameWindow, !app.isTerminated else { return false }
            return shortcut?.stroke.emit(true, to: pid) ?? false
        }
        let command: DictationPlan.Command = supportsShortcut && !state.busy ? .shortcut : state.begin
        return perform(command, starting: true)
    }
    func finish(cancel: Bool, retryStarting: Bool = false) -> Bool? {
        let state = inspect()
        if isHold {
            guard !app.isTerminated else { return false }
            if cancel { _ = perform(state.end(cancel: true), starting: false) }
            return shortcut?.stroke.emit(false, to: pid) ?? false
        }
        if retryStarting && !cancel && (state.buttons.contains(.starting) || state.buttons == [.start]) {
            return nil
        }
        let command = state.end(cancel: cancel)
        if supportsShortcut && !cancel && command == .press(.stop) && sameWindow {
            return perform(.shortcut, starting: false)
        }
        return perform(command, starting: false)
    }
}

extension Composer {
    var hasOriginalWindow: Bool {
        guard app.isActive, !app.isTerminated, let window,
            let current = Self.element(root, kAXFocusedWindowAttribute)
        else { return false }
        return CFEqual(window, current)
    }

}
