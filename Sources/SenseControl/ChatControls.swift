import AppKit

// Store only semantic control metadata for the duration of one gesture. No text values.
struct ChatControls<Node: Hashable> {
    struct Control {
        let node: Node
        var names: [String] = []
        var help: String = ""
        var enabled = true
        var ancestors: [Node] = []
        var frame: CGRect?
        var multiline = false

        func matches(_ labels: [String]) -> Bool {
            names.contains { name in
                let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
                return !trimmed.isEmpty && labels.contains { $0.caseInsensitiveCompare(trimmed) == .orderedSame }
            }
        }

        func grouped(with other: Self, sameLine: Bool) -> Bool {
            if let a = frame, let b = other.frame, !a.isEmpty, !b.isEmpty {
                if sameLine {
                    return abs(a.midY - b.midY) <= max(10, max(a.height, b.height) * 0.6)
                        && abs(a.midX - b.midX) < 420
                }
                return b.midY >= a.minY - 12 && b.midY <= a.maxY + 145 && b.midX >= a.minX - 120
                    && b.midX <= a.maxX + 180
            }
            let limit = sameLine ? 3 : 5
            return !Set(ancestors.suffix(limit)).isDisjoint(with: other.ancestors.suffix(limit))
        }
    }

    var profile: MappingProfile
    var fields = [Control]()
    var buttons = [Control]()
    var focused: Node?

    private var microphones: [Control] {
        buttons.filter { $0.matches(profile.dictationLabels["start"] ?? []) }
    }

    var editor: Control? {
        let config = profile.fields
        let available = fields.filter(\.enabled)
        let named = available.filter { $0.matches(config.identifiers) || $0.matches(config.labels) }
        let mics = microphones
        let candidates =
            named.isEmpty
            ? available.filter { item in
                item.multiline && mics.contains { item.grouped(with: $0, sameLine: false) }
            } : named
        if let active = candidates.first(where: { $0.node == focused }) { return active }
        return candidates.count == 1 ? candidates[0] : nil
    }

    // Never use the draft submit tooltip as a queue action. Electron sometimes
    // splits adjacent queue actions into sibling groups or hides them until hover.
    var queuedAction: Control? {
        let config = profile.steering
        let markers = buttons.filter { $0.matches(config.rowLabels) }
        let actions = buttons.filter { $0.matches(config.steerLabels) }
        guard !actions.isEmpty else { return nil }
        let fieldFrame = editor?.frame
        let micFrames = microphones.compactMap(\.frame)
        let candidates = actions.filter { item in
            if let rect = item.frame, !rect.isEmpty {
                if micFrames.contains(where: { abs($0.midY - rect.midY) < 12 }) { return false }
                if let fieldFrame, rect.midY >= fieldFrame.minY { return false }
            }
            if let hints = config.steerHelp, !item.help.isEmpty,
                hints.contains(where: { $0.caseInsensitiveCompare(item.help) == .orderedSame })
            {
                return true
            }
            if markers.contains(where: { item.grouped(with: $0, sameLine: true) }) { return true }
            // A text-labelled Steer button above the editor is distinct from its
            // bottom-right submit icon even if all other row actions are hidden.
            guard let rect = item.frame, let fieldFrame, !rect.isEmpty, !fieldFrame.isEmpty else { return false }
            return rect.midY < fieldFrame.minY && fieldFrame.minY - rect.midY <= 340
                && rect.midX >= fieldFrame.minX - 90 && rect.midX <= fieldFrame.maxX + 160
        }
        // The lowest row is closest to the draft. A disabled newest item must not
        // cause an older item to be sent instead.
        return candidates.sorted { ($0.frame?.midY ?? 0) > ($1.frame?.midY ?? 0) }.first
    }
}

extension Composer {
    typealias Controls = ChatControls<AXUIElement>

    private static func controlFrame(_ node: AXUIElement) -> CGRect? {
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

    // Search outward from the focused element, then from the bottom of the window.
    // Use global AX coordinates only to compare controls, never to click a guessed point.
    func controls(queue: Bool) -> Controls {
        var result = Controls(profile: profile)
        guard hasOriginalWindow, let window else { return result }
        let focus = Self.element(root, kAXFocusedUIElementAttribute)
        result.focused = focus
        let until = ProcessInfo.processInfo.systemUptime + (queue ? 0.32 : 0.14)
        var visited = Set<AXUIElement>()
        let names =
            (profile.dictationLabels["start"] ?? [])
            + (queue ? profile.steering.steerLabels + profile.steering.rowLabels : [])
        var done: Bool { visited.count >= 600 || ProcessInfo.processInfo.systemUptime >= until }
        func scan(_ node: AXUIElement, _ path: [AXUIElement]) {
            guard !done, path.count < 42, visited.insert(node).inserted else { return }
            let role = Self.read(node, kAXRoleAttribute) as? String
            func strings(_ keys: [String]) -> [String] { keys.compactMap { Self.read(node, $0) as? String } }
            if role == kAXButtonRole || role == "AXMenuButton" || role == kAXPopUpButtonRole {
                var item = Controls.Control(
                    node: node, names: strings([kAXDescriptionAttribute, kAXTitleAttribute]))
                guard item.matches(names) else { return }
                item.ancestors = path
                item.frame = Self.controlFrame(node)
                if queue && item.matches(profile.steering.steerLabels) {
                    item.enabled = Self.read(node, kAXEnabledAttribute) as? Bool != false
                    item.help = Self.read(node, kAXHelpAttribute) as? String ?? ""
                }
                result.buttons.append(item)
                return
            }
            if role == kAXTextAreaRole || role == kAXTextFieldRole
                || (role == kAXGroupRole && Self.read(node, "AXEditable") as? Bool == true)
            {
                let subrole = Self.read(node, kAXSubroleAttribute) as? String
                guard subrole != "AXSecureTextField", subrole != "AXSearchField" else { return }
                let titles = strings([
                    "AXDOMIdentifier", kAXIdentifierAttribute, kAXPlaceholderValueAttribute,
                    kAXDescriptionAttribute, kAXTitleAttribute,
                ])
                let item = Controls.Control(
                    node: node, names: titles,
                    enabled: Self.read(node, kAXEnabledAttribute) as? Bool != false, ancestors: path,
                    frame: Self.controlFrame(node), multiline: role != kAXTextFieldRole)
                result.fields.append(item)
                return
            }
            if role == kAXStaticTextRole || role == kAXImageRole || role == "AXLink" || role == kAXToolbarRole {
                return
            }
            guard let children = Self.read(node, kAXChildrenAttribute) as? [AXUIElement] else { return }
            for child in children.reversed().prefix(120) {
                scan(child, path + [node])
                if done { break }
            }
        }
        if var current = focus {
            for _ in 0..<10 {
                guard !done, let parent = Self.element(current, kAXParentAttribute), !CFEqual(parent, root) else {
                    break
                }
                scan(parent, [])
                if CFEqual(parent, window) || (queue ? result.queuedAction != nil : result.editor != nil) {
                    break
                }
                current = parent
            }
        }
        if !done && (queue ? result.queuedAction == nil : result.editor == nil) { scan(window, []) }
        return result
    }

    func focusEditor() -> Bool {
        guard hasOriginalWindow, FocusTarget.acceptsInput(pid: pid, strict: false) else { return false }
        let snapshot = controls(queue: false)
        guard let editor = snapshot.editor, hasOriginalWindow else { return false }
        if snapshot.focused == editor.node { return true }
        AXUIElementSetAttributeValue(editor.node, kAXFocusedAttribute as CFString, kCFBooleanTrue)
        return editorIsFocused(editor.node)
    }
    private func editorIsFocused(_ editor: AXUIElement) -> Bool {
        guard hasOriginalWindow, let actual = Self.element(root, kAXFocusedUIElementAttribute) else {
            return false
        }
        return CFEqual(actual, editor) || Self.read(editor, kAXFocusedAttribute) as? Bool == true
    }

    enum SteerResult { case pressed, unavailable, disabled, busy, uncertain, changed, failed }
    func steerQueued() -> SteerResult {
        guard app.bundleIdentifier == profile.primaryBundle, hasOriginalWindow else { return .changed }
        guard let action = controls(queue: true).queuedAction else { return .unavailable }
        guard action.enabled else { return .disabled }
        guard !inspect().busy else { return .busy }
        guard hasOriginalWindow else { return .changed }
        guard Self.read(action.node, kAXEnabledAttribute) as? Bool != false else { return .disabled }
        switch AXUIElementPerformAction(action.node, kAXPressAction as CFString) {
        case .success: return .pressed
        case .cannotComplete: return .uncertain
        default: return .failed
        }
    }
}
