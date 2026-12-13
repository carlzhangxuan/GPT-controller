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

protocol PickerWindow: AnyObject {
    var valid: Bool { get }
    var preferFullList: Bool { get }
    func revealModelList() -> Bool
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
        case reveal
        case arrow(Int)
        case confirm
    }
    private var steps: [Step] = []
    private var busy = false
    private var generation = 0
    private var picker: PadAction?
    private var confirming = false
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

    func select(_ action: PadAction, arrow: Int? = nil) {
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
            if picker == action {
                run()
                return
            }
            if action == .modelPicker && window.preferFullList
                && (picker == .effortPicker || window.open(.effortPicker))
            {
                // The desktop composer places "Select model" inside its
                // effort controls. Prefer that list over recent combinations.
                delay = picker == .effortPicker ? 0 : 0.18
                picker = .effortPicker
                steps.insert(.reveal, at: 0)
            } else if picker != nil {
                window.dismiss()
                picker = nil
                steps.insert(.open(action), at: 0)
                delay = 0.10
            } else {
                guard window.open(action) else {
                    cancel()
                    status("Picker shortcut unavailable. Check Mapping.")
                    return
                }
                picker = action
                status(action == .modelPicker ? "Models · Choose with ↑↓" : "Effort · Adjust with ←→")
                delay = 0.20
            }
        case .reveal:
            if window.revealModelList() {
                status("Models · Choose with ↑↓")
            } else {
                window.dismiss()
                guard window.open(.modelPicker) else {
                    cancel()
                    status("Model list unavailable. Check Mapping.")
                    return
                }
                status("Recent models · Choose with ↑↓")
            }
            picker = .modelPicker
            delay = 0.18
        case .arrow(let code):
            guard picker != nil, window.move(code) else {
                cancel()
                status("Selection stopped. Check ChatGPT.")
                return
            }
            delay = 0.055
        case .confirm:
            // This path must never call the ordinary submit action or send Return.
            let ok = window.confirm()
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

    func revealModelList() -> Bool {
        guard valid else { return false }
        let deadline = ProcessInfo.processInfo.systemUptime + 0.18
        var visited = Set<AXUIElement>()
        let labels = ["select model", "select chatgpt model"]
        func find(_ node: AXUIElement, depth: Int) -> AXUIElement? {
            guard depth > 0, visited.count < 460, ProcessInfo.processInfo.systemUptime < deadline,
                visited.insert(node).inserted
            else { return nil }
            let role = self.role(node)
            if ["AXButton", "AXMenuButton", "AXPopUpButton", "AXMenuItem"].contains(role) {
                let titles = [kAXDescriptionAttribute, kAXTitleAttribute].compactMap {
                    AXRead.read(node, $0) as? String
                }
                guard titles.contains(where: { labels.contains($0.lowercased()) }),
                    AXRead.read(node, kAXEnabledAttribute) as? Bool == true,
                    AXRead.read(node, "AXHidden") as? Bool != true, AXRead.controlFrame(node) != nil
                else { return nil }
                return node
            }
            guard
                !["AXStaticText", "AXTextField", "AXTextArea", "AXLink", "AXImage", "AXToolbar"].contains(
                    role),
                let children = AXRead.read(node, kAXChildrenAttribute) as? [AXUIElement]
            else { return nil }
            for child in children.reversed().prefix(100) {
                if let button = find(child, depth: depth - 1) { return button }
            }
            return nil
        }
        guard let button = find(window, depth: 35), valid else { return false }
        let result = AXUIElementPerformAction(button, kAXPressAction as CFString)
        return result == .success || result == .cannotComplete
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
    private func insideMenu(_ node: AXUIElement) -> Bool {
        var current = node
        for _ in 0..<10 {
            let role = role(current)
            if ["AXMenu", "AXList", "AXListBox", "AXPopover", "AXRadioGroup"].contains(role) { return true }
            guard role != "AXWebArea", let parent = AXRead.element(current, kAXParentAttribute),
                parent != window
            else { break }
            current = parent
        }
        return false
    }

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
