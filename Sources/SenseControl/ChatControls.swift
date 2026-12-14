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
    var answerField: Node?
    var verifiedEditor: Node?
    var truncated = false
    var blockedFocus = false
    var otherFieldFocused: Bool {
        fields.contains { $0.node == focused && $0.node != editor?.node }
    }

    private var microphones: [Control] {
        buttons.filter { $0.matchesCardLabel(profile.dictationLabels["start"] ?? []) }
    }

    // Only the ordinary footer qualifies. A floating Send elsewhere in the
    // window, a queue action and a Question button are never substitutes.
    var draftSend: Control? {
        guard !blockedFocus, !otherFieldFocused, question == nil, let labels = profile.fields.sendLabels, !labels.isEmpty,
            microphones.count == 1, let mic = microphones.first?.frame, !mic.isEmpty,
            fields.isEmpty || editor != nil else { return nil }
        if let editor, !editor.grouped(with: microphones[0], sameLine: false) { return nil }
        let choices = buttons.filter { button in
            guard button.matchesCardLabel(labels), let rect = button.frame, !rect.isEmpty,
                !button.matchesCardLabel(profile.steering.steerLabels + profile.steering.rowLabels),
                abs(rect.midY - mic.midY) <= 14, (8...155).contains(rect.midX - mic.midX)
            else { return false }
            return true
        }
        return choices.count == 1 ? choices[0] : nil
    }

    var editor: Control? {
        let config = profile.fields
        let available = fields.filter(\.enabled)
        let named = available.filter { $0.matches(config.identifiers) || $0.matches(config.labels) }
        // During a toolbar repaint, the microphone and placeholder can vanish.
        // Reuse only the very same focused, previously verified multiline field.
        if named.isEmpty, let verifiedEditor, focused == verifiedEditor,
            let field = available.first(where: { $0.node == verifiedEditor && $0.multiline }),
            !field.matches(profile.questions.fields), !blockedFocus {
            return field
        }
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
    var queuedAction: Control? { queuedActions.first }
    var queuedActions: [Control] {
        let config = profile.steering
        let markers = buttons.filter { $0.matches(config.rowLabels) }
        let actions = buttons.filter { $0.matchesCardLabel(config.steerLabels) }
        guard !actions.isEmpty else { return [] }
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
            guard let rect = item.frame, !rect.isEmpty else { return false }
            // Electron can temporarily omit the editable node after dictation.
            // Only consider a labelled queue action clearly above a unique mic.
            guard let fieldFrame, !fieldFrame.isEmpty else {
                guard fields.isEmpty, micFrames.count == 1, let mic = micFrames.first else { return false }
                return (55...340).contains(mic.midY - rect.midY) && abs(rect.midX - mic.midX) <= 210
            }
            return rect.midY < fieldFrame.minY && fieldFrame.minY - rect.midY <= 340
                && rect.midX >= fieldFrame.minX - 90 && rect.midX <= fieldFrame.maxX + 160
        }
        // The lowest row is closest to the draft. A disabled newest item must not
        // cause an older item to be sent instead.
        return candidates.sorted { ($0.frame?.midY ?? 0) > ($1.frame?.midY ?? 0) }
    }
}

extension Composer {
    typealias Controls = ChatControls<AXUIElement>

    func controls(queue: Bool) -> Controls {
        guard hasOriginalWindow, let window else { return Controls(profile: profile) }
        let until = ProcessInfo.processInfo.systemUptime + (queue ? 0.35 : 0.24)
        let probes: [(CGFloat, CGFloat)] = [(0.53, 94), (0.61, 50), (0.45, 166)]
        lazy var bounds = Self.controlFrame(window)
        func hint(_ index: Int) -> AXUIElement? {
            guard probes.indices.contains(index), let rect = bounds, rect.width >= 260, rect.height >= 180
            else { return nil }
            let (x, inset) = probes[index]
            var hit: AXUIElement?
            let result = AXUIElementCopyElementAtPosition(
                root, Float(rect.minX + rect.width * x), Float(rect.maxY - inset), &hit)
            return result == .success ? hit : nil
        }
        var result = Controls.scan(
            profile: profile, queue: queue, window: window,
            focus: Self.element(root, kAXFocusedUIElementAttribute), answer: answerField,
            hint: hint, attribute: { Self.read($0, $1) },
            frame: Self.controlFrame, expired: { ProcessInfo.processInfo.systemUptime >= until })
        result.verifiedEditor = verifiedEditor
        return result
    }

    func focusEditor(using existing: Controls? = nil) -> Bool {
        guard hasOriginalWindow, FocusTarget.acceptsInput(pid: pid, strict: false) else { return false }
        let snapshot = existing ?? controls(queue: false)
        let card = snapshot.question
        if let card {
            answeringQuestion = true
            if let node = card.field?.node { answerField = node }
        }
        let candidate = answeringQuestion ? card?.field : snapshot.editor
        guard let editor = candidate, hasOriginalWindow else { return false }
        if snapshot.focused != editor.node || !editorIsFocused(editor.node) {
            AXUIElementSetAttributeValue(editor.node, kAXFocusedAttribute as CFString, kCFBooleanTrue)
            guard editorIsFocused(editor.node) else { return false }
        }
        if !answeringQuestion { verifiedEditor = editor.node }
        return true
    }
    func editorIsFocused(_ editor: AXUIElement) -> Bool {
        guard hasOriginalWindow, let actual = Self.element(root, kAXFocusedUIElementAttribute) else {
            return false
        }
        return CFEqual(actual, editor) || Self.read(editor, kAXFocusedAttribute) as? Bool == true
    }
}
