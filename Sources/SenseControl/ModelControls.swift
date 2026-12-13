import AppKit
import Carbon.HIToolbox
import ControllerCore

// The combination uses physical D-pad edges. Outside the combination the
// configured, ordinary arrow actions remain independent.
struct ModelDirection: Equatable {
    let picker: PadAction
    let code: Int

    init?(_ key: PadKey) {
        switch key {
        case .up:
            picker = .modelPicker
            code = kVK_UpArrow
        case .down:
            picker = .modelPicker
            code = kVK_DownArrow
        case .left:
            picker = .effortPicker
            code = kVK_LeftArrow
        case .right:
            picker = .effortPicker
            code = kVK_RightArrow
        default: return nil
        }
    }
}

extension ChatKeymap {
    func pickerShortcut(_ action: PadAction, _ prefs: Preferences) -> Shortcut? {
        guard action.isPicker, let candidate = shortcut(action, prefs), candidate.valid(for: action)
        else { return nil }
        let other: PadAction = action == .modelPicker ? .effortPicker : .modelPicker
        guard ![.send, .talk, .cancel, other].contains(where: { shortcut($0, prefs) == candidate })
        else { return nil }
        return candidate
    }
}

// Separate the effort menu's actionable switch from the list's static heading.
// Only consider metadata inside the focused menu. Never inspect the draft.
struct ModelMenu<Node: Hashable> {
    private var switches = Set<Node>()
    private var heading = false
    private var effort = false
    private var choices = 0
    private var modelNames = 0

    var modelSwitch: Node? { switches.count == 1 ? switches.first : nil }
    var showsModels: Bool {
        switches.isEmpty && !effort && ((heading && choices > 0) || modelNames >= 2)
    }

    mutating func observe(_ node: Node, role: String, names: [String], control: Bool) {
        let labels = names.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        let select = labels.contains("select model") || labels.contains("select chatgpt model")
        if role == "AXSlider" || labels.contains("power") || labels.contains("auto mode") {
            effort = true
        }
        if control {
            if select { switches.insert(node) }
            choices += 1
            if labels.contains(where: { $0.hasPrefix("gpt-") || $0.hasPrefix("gpt ") }) {
                modelNames += 1
            }
        } else if select || labels.contains("recent models") {
            heading = true
        }
    }
}

protocol PickerWindow: AnyObject {
    var valid: Bool { get }
    var preferFullList: Bool { get }
    var modelListVisible: Bool { get }
    func revealModelList(keyboard: Bool)
    func open(_ picker: PadAction) -> Bool
    func move(_ key: Int) -> Bool
    func confirm() -> Bool
    func dismiss()
}

// Queue rapid presses during menu animation. Discard the entire queue on
// cancellation, a different window or a profile change.
final class ModelControls {
    private let window: PickerWindow
    private let status: (String) -> Void
    private let later: (Double, @escaping () -> Void) -> Void
    private enum Step {
        case open(PadAction)
        case findList(Int)
        case direct
        case verifyDirect(Int)
        case arrow(Int)
        case confirm
    }
    private var steps: [Step] = []
    private var busy = false
    private var generation = 0
    private var picker: PadAction?
    private var confirming = false
    private var pendingTap: PadKey?
    private(set) var ownsSelection = false
    var valid: Bool { window.valid }

    init(
        window: PickerWindow, status: @escaping (String) -> Void,
        later: @escaping (Double, @escaping () -> Void) -> Void = { interval, work in
            DispatchQueue.main.asyncAfter(deadline: .now() + interval, execute: work)
        }
    ) {
        self.window = window
        self.status = status
        self.later = later
    }

    // Resolve a solo press on release. Any second button consumes the tap,
    // including Cancel, Send and buttons with no binding.
    func pressModifier(_ key: PadKey) {
        guard valid else { return }
        pendingTap = key
        status("Release for models · ↑↓ Models · ←→ Effort")
    }

    func consumeTap() { pendingTap = nil }

    func releaseModifier(_ key: PadKey) {
        guard key == pendingTap else { return }
        consumeTap()
        guard valid else { return }
        status("Opening models…")
        select(.modelPicker)
    }

    func select(_ action: PadAction, arrow: Int? = nil) {
        consumeTap()
        guard action.isPicker, !confirming, steps.count < 24 else { return }
        ownsSelection = true
        steps.append(.open(action))
        if let arrow { steps.append(.arrow(arrow)) }
        run()
    }

    func navigate(_ direction: ModelDirection, modifier: Bool) {
        if modifier {
            select(direction.picker, arrow: direction.code)
        } else if ownsSelection && !confirming && steps.count < 24 {
            steps.append(.arrow(direction.code))
            run()
        }
    }

    func confirm() {
        guard ownsSelection, !confirming else { return }
        confirming = true
        steps.append(.confirm)
        run()
    }

    func cancel(dismiss: Bool = false) {
        consumeTap()
        generation &+= 1
        steps.removeAll()
        if dismiss && picker != nil && window.valid { window.dismiss() }
        picker = nil
        confirming = false
        busy = false
        ownsSelection = false
    }

    private func run() {
        guard !busy, !steps.isEmpty else { return }
        guard window.valid else {
            cancel()
            status("ChatGPT window changed. Selection canceled.")
            return
        }
        let delay: Double
        switch steps.removeFirst() {
        case .open(let action):
            if action == .modelPicker && window.modelListVisible {
                picker = .modelPicker
                status("Models · Choose with ↑↓")
                run()
                return
            }
            if action == .effortPicker && picker == action {
                run()
                return
            }
            if action == .modelPicker && window.preferFullList
                && (picker == .effortPicker || window.open(.effortPicker))
            {
                delay = picker == .effortPicker ? 0 : 0.15
                picker = .effortPicker
                steps.insert(.findList(0), at: 0)
            } else if picker != nil && picker != action {
                window.dismiss()
                picker = nil
                steps.insert(.open(action), at: 0)
                delay = 0.12
            } else if action == .modelPicker {
                steps.insert(.direct, at: 0)
                delay = 0
            } else {
                guard window.open(.effortPicker) else {
                    cancel()
                    status("Effort shortcut unavailable. Check Mapping.")
                    return
                }
                picker = .effortPicker
                status("Effort · Adjust with ←→")
                delay = 0.20
            }
        case .findList(let attempt):
            // A successful AXPress can leave the effort view unchanged. Wait for
            // model choices, then retry only a still-visible model switch.
            if window.modelListVisible {
                picker = .modelPicker
                status("Models · Choose with ↑↓")
                run()
                return
            }
            if attempt >= 6 {
                window.dismiss()
                picker = nil
                steps.insert(.direct, at: 0)
                delay = 0.14
            } else {
                if attempt == 0 || attempt == 3 { window.revealModelList(keyboard: attempt == 3) }
                steps.insert(.findList(attempt + 1), at: 0)
                delay = 0.09
            }
        case .direct:
            guard window.open(.modelPicker) else {
                cancel()
                status("Model shortcut unavailable. Check Mapping.")
                return
            }
            picker = .modelPicker
            steps.insert(.verifyDirect(4), at: 0)
            delay = 0.18
        case .verifyDirect(let remaining):
            if window.modelListVisible {
                status(window.preferFullList ? "Recent models · Choose with ↑↓" : "Models · Choose with ↑↓")
                run()
                return
            }
            guard remaining > 0 else {
                // Consume a pending × even on failure. Do not fall through to Send.
                steps.removeAll()
                confirming = false
                status("Model list unavailable. Press ○ to exit.")
                return
            }
            steps.insert(.verifyDirect(remaining - 1), at: 0)
            delay = 0.09
        case .arrow(let code):
            guard let picker, picker != .modelPicker || window.modelListVisible, window.move(code) else {
                cancel()
                status("Selection stopped. Check ChatGPT.")
                return
            }
            delay = 0.055
        case .confirm:
            // This path must never call the ordinary submit action or send Return.
            let ok = (picker != .modelPicker || window.modelListVisible) && window.confirm()
            confirming = false
            if ok { cancel() }
            status(ok ? "Selection requested." : "No focused choice. Nothing sent. Cancel to exit.")
            return
        }
        busy = true
        let id = generation
        later(delay) { [weak self] in
            guard let self, self.generation == id else { return }
            self.busy = false
            self.run()
        }
    }
}

// Limit the session to the ChatGPT window that was frontmost on the initial
// press. Do not activate an app, move the pointer or focus the draft.
final class ChatPickerWindow: PickerWindow {
    private let app: NSRunningApplication
    private let root: AXUIElement
    private let window: AXUIElement
    private let prefs: Preferences
    private let map: ChatKeymap
    private var pid: pid_t { app.processIdentifier }

    init?(prefs: Preferences, map: ChatKeymap) {
        guard let app = NSWorkspace.shared.frontmostApplication,
            prefs.permits(app.bundleIdentifier), app.bundleIdentifier == prefs.profile.primaryBundle
        else { return nil }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 0.1)
        AXUIElementSetAttributeValue(root, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        guard let window = AXRead.element(root, kAXFocusedWindowAttribute) else { return nil }
        self.app = app
        self.root = root
        self.window = window
        self.map = map
        self.prefs = prefs
    }

    var valid: Bool {
        app.isActive && !app.isTerminated && AXIsProcessTrusted()
            && AXRead.element(root, kAXFocusedWindowAttribute) == window
            && FocusTarget.acceptsInput(pid: pid, strict: false)
    }

    func open(_ picker: PadAction) -> Bool {
        guard valid, let shortcut = map.pickerShortcut(picker, prefs) else { return false }
        return shortcut.stroke.post(to: pid)
    }

    var preferFullList: Bool {
        map.source(.modelPicker, prefs) == "Default" && map.pickerShortcut(.modelPicker, prefs) != nil
    }

    // Work from the focused popover. "Select model" also labels the composer
    // behind it, so a matching button anywhere in the window is insufficient.
    private func menuRoot(_ node: AXUIElement) -> AXUIElement? {
        var current = node
        var group: AXUIElement?
        for _ in 0..<16 {
            let kind = role(current)
            if ["AXMenu", "AXPopover", "AXListBox", "AXDialog"].contains(kind) { return current }
            if ["AXList", "AXRadioGroup"].contains(kind) { group = current }
            guard kind != "AXWebArea", let parent = AXRead.element(current, kAXParentAttribute),
                parent != window else { break }
            current = parent
        }
        return group
    }

    private func menu() -> ModelMenu<AXUIElement> {
        var result = ModelMenu<AXUIElement>()
        guard let focused = focus, let container = menuRoot(focused) else { return result }
        let deadline = ProcessInfo.processInfo.systemUptime + 0.12
        var visited = Set<AXUIElement>()
        func visit(_ node: AXUIElement, depth: Int) {
            guard depth > 0, visited.count < 160, ProcessInfo.processInfo.systemUptime < deadline,
                visited.insert(node).inserted else { return }
            let kind = role(node)
            guard !["AXTextArea", "AXTextField", "AXWebArea", "AXLink", "AXImage"].contains(kind),
                AXRead.read(node, "AXHidden") as? Bool != true else { return }
            let isControl = Self.selectable(role: kind, inMenu: true)
                || ["AXMenuButton", "AXPopUpButton"].contains(kind)
            if isControl || ["AXStaticText", "AXHeading", "AXMenu", "AXSlider"].contains(kind) {
                var names = [kAXDescriptionAttribute, kAXTitleAttribute].compactMap {
                    AXRead.read(node, $0) as? String
                }
                if kind == "AXStaticText", let title = AXRead.read(node, kAXValueAttribute) as? String {
                    names.append(title)
                }
                result.observe(node, role: kind, names: names, control: isControl)
                if isControl || kind == "AXStaticText" { return }
            }
            guard let children = AXRead.read(node, kAXChildrenAttribute) as? [AXUIElement] else { return }
            for child in children.prefix(80) {
                visit(child, depth: depth - 1)
            }
        }
        visit(container, depth: 14)
        return result
    }

    var modelListVisible: Bool { menu().showsModels }

    func revealModelList(keyboard: Bool) {
        guard valid, let item = menu().modelSwitch,
            AXRead.read(item, kAXEnabledAttribute) as? Bool != false,
            AXRead.controlFrame(item) != nil, valid else { return }
        AXUIElementSetAttributeValue(item, kAXFocusedAttribute as CFString, kCFBooleanTrue)
        guard valid else { return }
        if keyboard && focus == item && menu().modelSwitch == item && focus == item {
            KeyStroke(kVK_Space).post(to: pid)
        } else {
            AXUIElementPerformAction(item, kAXPressAction as CFString)
        }
    }

    func move(_ key: Int) -> Bool {
        guard valid, [kVK_LeftArrow, kVK_RightArrow, kVK_UpArrow, kVK_DownArrow].contains(key)
        else { return false }
        return KeyStroke(key).post(to: pid)
    }

    private var focus: AXUIElement? { AXRead.element(root, kAXFocusedUIElementAttribute) }

    private func role(_ node: AXUIElement) -> String {
        AXRead.read(node, kAXRoleAttribute) as? String ?? ""
    }
    private func insideMenu(_ node: AXUIElement) -> Bool { menuRoot(node) != nil }

    static func selectable(role: String, inMenu: Bool) -> Bool {
        switch role {
        case "AXMenuItem", "AXMenuItemRadio", "AXMenuItemCheckbox", "AXListBoxOption": return true
        case "AXButton", "AXRadioButton", "AXRow", "AXOption": return inMenu
        default: return false
        }
    }

    func confirm() -> Bool {
        guard valid, let focused = focus else { return false }
        let selected = AXRead.read(focused, kAXSelectedChildrenAttribute) as? [AXUIElement]
        let item =
            AXRead.element(focused, "AXActiveDescendant")
            ?? (selected?.count == 1 ? selected?.first : nil) ?? focused
        let labels = [kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute].compactMap {
            AXRead.read(item, $0) as? String
        }
        let blocked = prefs.profile.questions.actions + prefs.profile.steering.steerLabels + ["Send message"]
        guard
            !labels.contains(where: { label in
                blocked.contains { $0.caseInsensitiveCompare(label) == .orderedSame }
            })
        else { return false }
        guard Self.selectable(role: role(item), inMenu: insideMenu(item)),
            AXRead.read(item, kAXEnabledAttribute) as? Bool != false,
            valid, focus == focused
        else { return false }
        return AXUIElementPerformAction(item, kAXPressAction as CFString) == .success
    }

    func dismiss() {
        guard valid, let item = focus else { return }
        let role = role(item)
        guard insideMenu(item) || Self.selectable(role: role, inMenu: false) || role == "AXSlider"
        else { return }
        KeyStroke(kVK_Escape).post(to: pid)
    }
}
