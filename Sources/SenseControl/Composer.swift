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
    private let root: AXUIElement
    private let window: AXUIElement?
    private var buttons: [DictationButton: AXUIElement] = [:]
    private let shortcut: Shortcut?
    private let mode: TriggerMode
    private let profile: MappingProfile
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
        self.window = Self.element(root, kAXFocusedWindowAttribute)
    }

    private static func read(_ node: AXUIElement, _ key: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(node, key as CFString, &value) == .success else { return nil }
        return value
    }
    private static func element(_ node: AXUIElement, _ key: String) -> AXUIElement? {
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

// Both the draft submit button and a queued item can say "Steer". Only accept a
// button grouped with queue-specific actions. Never infer a match from chat text.
struct QueueControls<Node: Hashable> {
    enum Match {
        case enabled(Node)
        case disabled
    }
    private let actions: Set<String>
    private let markers: Set<String>
    private var seenMarkers = Set<Node>()
    private var candidates = [Node: Match]()
    init(_ config: QueueMapping) {
        actions = Set(config.steerLabels.map { $0.lowercased() })
        markers = Set(config.rowLabels.map { $0.lowercased() })
    }

    mutating func visit(_ button: Node, names: [String], enabled: Bool, group: Node) -> Match? {
        let labels = Set(names.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() })
        if !markers.isDisjoint(with: labels) {
            seenMarkers.insert(group)
            return candidates[group]
        } else if !actions.isDisjoint(with: labels) {
            let match: Match = enabled ? .enabled(button) : .disabled
            if seenMarkers.contains(group) { return match }
            if candidates[group] == nil { candidates[group] = match }
        }
        return nil
    }
}

extension Composer {
    var hasOriginalWindow: Bool {
        guard app.isActive, !app.isTerminated, let window,
            let current = Self.element(root, kAXFocusedWindowAttribute)
        else { return false }
        return CFEqual(window, current)
    }

    enum SteerResult { case pressed, unavailable, busy, uncertain }
    func steerQueued() -> SteerResult {
        guard app.bundleIdentifier == profile.primaryBundle, hasOriginalWindow, let window else {
            return .unavailable
        }
        var controls = QueueControls<AXUIElement>(profile.steering)
        let until = ProcessInfo.processInfo.systemUptime + 0.24
        var visited = Set<AXUIElement>()
        var match: QueueControls<AXUIElement>.Match?
        var done: Bool { match != nil || visited.count >= 420 || ProcessInfo.processInfo.systemUptime >= until }

        func scan(_ node: AXUIElement, group: AXUIElement? = nil, depth: Int = 0) {
            guard !done, depth < 36, visited.insert(node).inserted else { return }
            let role = Self.read(node, kAXRoleAttribute) as? String
            if role == kAXButtonRole {
                guard let group else { return }
                let labels = [kAXDescriptionAttribute, kAXTitleAttribute].compactMap {
                    Self.read(node, $0) as? String
                }
                match = controls.visit(
                    node, names: labels, enabled: Self.read(node, kAXEnabledAttribute) as? Bool != false,
                    group: group)
                return
            }
            if role == kAXStaticTextRole || role == kAXTextAreaRole || role == kAXTextFieldRole
                || role == kAXImageRole || role == "AXLink"
            {
                return
            }
            guard let children = Self.read(node, kAXChildrenAttribute) as? [AXUIElement] else { return }
            // Ignore single-child wrappers, but never pair buttons from different rows.
            let row = children.count > 1 ? node : group
            // The last queued item normally sits closest to the composer.
            for child in children.reversed().prefix(100) {
                scan(child, group: row, depth: depth + 1)
                if done { break }
            }
        }
        if var child = Self.element(root, kAXFocusedUIElementAttribute) {
            for _ in 0..<10 {
                guard !done, let parent = Self.element(child, kAXParentAttribute),
                    !CFEqual(parent, root)
                else { break }
                scan(parent)
                if CFEqual(parent, window) { break }
                child = parent
            }
        }
        if !done { scan(window) }
        guard case .enabled(let button) = match, hasOriginalWindow else { return .unavailable }
        guard !inspect().busy, hasOriginalWindow else { return .busy }
        guard Self.read(button, kAXEnabledAttribute) as? Bool != false else { return .unavailable }
        // Never retry a timeout or fall back to a keystroke that might submit a second draft.
        switch AXUIElementPerformAction(button, kAXPressAction as CFString) {
        case .success: return .pressed
        case .cannotComplete: return .uncertain
        default: return .unavailable
        }
    }
}
