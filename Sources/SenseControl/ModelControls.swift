import AppKit
import Carbon.HIToolbox
import ControllerCore

// The combination uses physical D-pad edges. Outside the combination the
// configured, ordinary arrow actions remain independent.
struct ModelDirection: Equatable {
    let code: Int

    init?(_ key: PadKey) {
        switch key {
        case .up:
            code = kVK_UpArrow
        case .down:
            code = kVK_DownArrow
        case .left:
            code = kVK_LeftArrow
        case .right:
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

extension ChatControls.Control {
    var isModelButton: Bool {
        let labels = (names + [help]).map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        guard !labels.contains(where: { $0.contains("send") || $0.contains("dictate") || $0.contains("steer") })
        else { return false }
        return labels.contains { label in
            ["select model", "select chatgpt model", "choose model"].contains(label)
                || label.range(of: #"^(gpt[- ]?\d|o[134]\b|select model[, :])"#, options: .regularExpression)
                    != nil
        }
    }
}

extension ChatControls {
    // A model name in the sidebar, transcript, or settings isn't a composer control.
    var modelButton: Control? {
        let microphones = buttons.filter { $0.matches(profile.dictationLabels["start"] ?? []) }
        let field = editor?.frame
        let items = buttons.filter { item in
            guard item.isModelButton, item.enabled, let rect = item.frame, !rect.isEmpty else { return false }
            if microphones.contains(where: { mic in
                guard let frame = mic.frame else { return false }
                return abs(frame.midY - rect.midY) <= 16 && rect.midX < frame.midX
                    && frame.midX - rect.midX < 900
            }) {
                return true
            }
            guard let field, rect.midX >= field.minX - 36, rect.midX <= field.maxX + 36 else { return false }
            return rect.midY >= field.minY && rect.midY <= field.maxY + 90
        }
        return items.count == 1 ? items.first : nil
    }
}

protocol PickerWindow: AnyObject {
    var valid: Bool { get }
    var menuVisible: Bool { get }
    func openComposerMenu() -> Bool
    func open(_ picker: PadAction) -> Bool
    func move(_ key: Int) -> Bool
    func confirm() -> Bool
    func dismiss()
}

// One native menu owns the entire gesture, including directions pressed while
// the menu animates in. Releasing L2 never synthesizes a second action.
final class ModelControls {
    private let window: PickerWindow
    private let status: (String) -> Void
    private let later: (Double, @escaping () -> Void) -> Void
    private enum Step {
        case arrow(Int)
        case confirm
    }
    private var steps: [Step] = []
    private var busy = false
    private var generation = 0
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

    func pressModifier() { begin(composer: true) { window.openComposerMenu() } }

    func select(_ action: PadAction) {
        guard action.isPicker else { return }
        begin(composer: false) { window.open(action) }
    }

    private func begin(composer: Bool, _ start: () -> Bool) {
        guard window.valid, !busy else { return }
        if ownsSelection && window.menuVisible { return }
        cancel()
        ownsSelection = true
        guard start() else {
            ownsSelection = composer
            status(composer ? "Model button unavailable. Press ○ to exit." : "Shortcut unavailable. Check Mapping.")
            return
        }
        busy = true
        status("Opening model menu…")
        waitForMenu(7)
    }

    private func waitForMenu(_ remaining: Int) {
        let id = generation
        later(0.08) { [weak self] in
            guard let self, self.generation == id else { return }
            guard self.valid else {
                self.cancel()
                return
            }
            if self.window.menuVisible {
                self.busy = false
                self.status("Model menu · Navigate with ↑ ↓ ← →")
                self.run()
            } else if remaining > 0 {
                self.waitForMenu(remaining - 1)
            } else {
                self.stopNavigation()
            }
        }
    }

    func navigate(_ direction: ModelDirection) {
        guard ownsSelection, !confirming, steps.count < 24 else { return }
        steps.append(.arrow(direction.code))
        run()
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
        if dismiss && ownsSelection && window.valid && window.menuVisible { window.dismiss() }
        confirming = false
        busy = false
        ownsSelection = false
    }

    private func stopNavigation() {
        // Keep × away from the draft until the user explicitly exits or retries.
        cancel()
        ownsSelection = true
        status("Menu unconfirmed. Press ○ to exit.")
    }

    private func run() {
        guard !busy, !steps.isEmpty else { return }
        guard valid && window.menuVisible else {
            stopNavigation()
            return
        }
        switch steps.removeFirst() {
        case .arrow(let code):
            guard window.move(code) else {
                stopNavigation()
                return
            }
            busy = true
            let id = generation
            later(0.055) { [weak self] in
                guard let self, self.generation == id else { return }
                self.busy = false
                self.run()
            }
        case .confirm:
            let ok = window.confirm()
            confirming = false
            if ok { cancel() }
            status(ok ? "Selection requested." : "No focused choice. Nothing sent. Cancel to exit.")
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
        trigger = nil
        requested = shortcut.stroke.post(to: pid)
        return requested
    }

    private var trigger: AXUIElement?
    private var requested = false

    func openComposerMenu() -> Bool {
        guard valid else { return false }
        requested = false
        trigger = nil
        let composer = Composer(app, prefs: prefs, map: map)
        guard let button = composer.controls(queue: false, includeModels: true).modelButton,
            let rect = AXRead.controlFrame(button.node),
            let point = ButtonPoint(bounds: rect, previous: .zero),
            valid
        else { return false }
        if AXRead.read(button.node, kAXExpandedAttribute) as? Bool != true {
            guard composer.clickModelButton(button.node, point: point) else { return false }
        }
        trigger = button.node
        requested = true
        return true
    }

    var menuVisible: Bool {
        guard requested, valid, let focused = focus else { return false }
        if let trigger, AXRead.read(trigger, kAXExpandedAttribute) as? Bool == true { return true }
        guard let menu = menuRoot(focused) else { return false }
        if let trigger, let anchor = AXRead.controlFrame(trigger), let bounds = AXRead.controlFrame(menu) {
            return bounds.intersects(anchor.insetBy(dx: -80, dy: -90))
        }
        return trigger == nil
    }

    private func menuRoot(_ node: AXUIElement) -> AXUIElement? {
        var current = node
        for _ in 0..<16 {
            let kind = role(current)
            if ["AXMenu", "AXPopover", "AXListBox", "AXList", "AXRadioGroup"].contains(kind) {
                return current
            }
            guard kind != "AXWebArea", let parent = AXRead.element(current, kAXParentAttribute),
                parent != window
            else { break }
            current = parent
        }
        return nil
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
        guard menuVisible, let focused = focus, insideMenu(focused) else { return false }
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
        guard insideMenu(item), Self.selectable(role: role(item), inMenu: true),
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
