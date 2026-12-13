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

enum ModelScreen { case effort, models }

struct ModelMenu<Node: Hashable> {
    var triggers = Set<Node>()
    var models = Set<Node>()
    var slider = false
    var heading = false
    var screen: ModelScreen? {
        if slider || !triggers.isEmpty { return .effort }
        return heading || models.count >= 2 ? .models : nil
    }
    var modelSwitch: Node? {
        guard screen == .effort else { return nil }
        let candidates = triggers.isEmpty ? models : triggers
        return candidates.count == 1 ? candidates.first : nil
    }

    mutating func observe(_ node: Node, role: String, labels: [String], control: Bool) {
        let names = labels.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        let select = names.contains("select model") || names.contains("select chatgpt model")
        if role == "AXSlider" || names.contains("power") || names.contains("auto mode") {
            slider = true
        }
        if control {
            if select { triggers.insert(node) }
            if names.contains(where: { $0.range(of: #"\bgpt[- ]?\d"#, options: .regularExpression) != nil }) {
                models.insert(node)
            }
        } else if select || names.contains("recent models") {
            heading = true
        }
    }
}

protocol PickerWindow: AnyObject {
    var valid: Bool { get }
    var screen: ModelScreen? { get }
    func expandModels() -> Bool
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
        case arrow(Int, effortOnly: Bool)
        case confirm
    }
    private var steps: [Step] = []
    private var busy = false
    private var generation = 0
    private var confirming = false
    private var listed = false
    private var stickArmed = false
    private var acceptsStick = false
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

    func pressModifier(stick: Stick = Stick()) {
        begin(composer: true) {
            acceptsStick = true
            stickArmed = hypot(stick.x, stick.y) <= 0.30
            return window.open(.effortPicker)
        }
    }

    // Each horizontal push is one step. Ignore drift and an already tilted stick.
    func moveStick(_ stick: Stick) {
        guard acceptsStick, !listed, !confirming else { return }
        if hypot(stick.x, stick.y) <= 0.30 {
            stickArmed = true
            return
        }
        guard stickArmed, abs(stick.x) >= 0.60, abs(stick.x) > abs(stick.y) else { return }
        stickArmed = false
        guard steps.count < 24 else { return }
        steps.append(.arrow(stick.x < 0 ? kVK_LeftArrow : kVK_RightArrow, effortOnly: true))
        run()
    }

    func select(_ action: PadAction) {
        guard action.isPicker else { return }
        begin(composer: false) { window.open(action) }
    }

    private func begin(composer: Bool, _ start: () -> Bool) {
        guard window.valid, !busy else { return }
        if ownsSelection && window.screen != nil { return }
        cancel()
        ownsSelection = true
        guard start() else {
            acceptsStick = false
            ownsSelection = composer
            status(
                composer ? "Model button unavailable. Press ○ to exit." : "Shortcut unavailable. Check Mapping."
            )
            return
        }
        busy = true
        status("Opening model menu…")
        waitForMenu(7, requireList: false)
    }

    private func waitForMenu(_ remaining: Int, requireList: Bool) {
        let id = generation
        later(0.08) { [weak self] in
            guard let self, self.generation == id else { return }
            guard self.valid else {
                self.cancel()
                return
            }
            if let screen = self.window.screen, !requireList || screen == .models {
                self.listed = screen == .models
                self.busy = false
                self.status(self.listed ? "Models · ↑↓ Choose · × Confirm" : "Effort · Left stick or ←→ · ↑ Models")
                self.run()
            } else if remaining > 0 {
                self.waitForMenu(remaining - 1, requireList: requireList)
            } else {
                self.stopNavigation()
            }
        }
    }

    func navigate(_ direction: ModelDirection) {
        guard ownsSelection, !confirming, steps.count < 24 else { return }
        steps.append(.arrow(direction.code, effortOnly: false))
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
        acceptsStick = false
        listed = false
        if dismiss && ownsSelection && window.valid && window.screen != nil { window.dismiss() }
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
        guard valid, let screen = window.screen, !listed || screen == .models else {
            stopNavigation()
            return
        }
        listed = screen == .models
        switch steps.removeFirst() {
        case .arrow(let code, let effortOnly):
            if listed && effortOnly {
                run()
                return
            }
            if !listed && code == kVK_UpArrow {
                acceptsStick = false
                guard window.expandModels() else {
                    stopNavigation()
                    return
                }
                busy = true
                waitForMenu(8, requireList: true)
                return
            }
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
            let ok = listed && window.confirm()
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
        requested = shortcut.stroke.post(to: pid)
        return requested
    }

    private var requested = false

    private func snapshot() -> ModelMenu<AXUIElement> {
        var result = ModelMenu<AXUIElement>()
        guard requested, valid, let focused = focus else { return result }
        let deadline = ProcessInfo.processInfo.systemUptime + 0.11
        var seen = Set<AXUIElement>()
        func visit(_ node: AXUIElement, _ depth: Int, inside: Bool) {
            guard depth > 0, seen.count < 300, ProcessInfo.processInfo.systemUptime < deadline,
                seen.insert(node).inserted
            else { return }
            let kind = role(node)
            guard !["AXTextArea", "AXTextField", "AXImage", "AXLink", "AXToolbar"].contains(kind) else {
                return
            }
            let inMenu = inside || ["AXMenu", "AXPopover", "AXListBox"].contains(kind)
            let control = Self.selectable(role: kind, inMenu: true) || kind == "AXPopUpButton"
            if !inMenu && (control || kind == "AXStaticText") { return }
            if inMenu {
                guard AXRead.read(node, "AXHidden") as? Bool != true else { return }
                var labels = [kAXDescriptionAttribute, kAXTitleAttribute].compactMap {
                    AXRead.read(node, $0) as? String
                }
                if kind == "AXStaticText", let name = AXRead.read(node, kAXValueAttribute) as? String {
                    labels.append(name)
                }
                result.observe(node, role: kind, labels: labels, control: control)
                if control || kind == "AXStaticText" { return }
            }
            guard let children = AXRead.read(node, kAXChildrenAttribute) as? [AXUIElement] else { return }
            for child in children.reversed().prefix(90) {
                visit(child, depth - 1, inside: inMenu)
                if !inMenu && result.screen != nil { break }
            }
        }
        if let container = menuRoot(focused) {
            visit(container, 16, inside: true)
        }
        // Electron can keep focus on the composer while a web menu is open.
        if result.screen == nil { visit(window, 36, inside: false) }
        if result.screen == nil && role(focused) == "AXSlider" { result.slider = true }
        return result
    }

    var screen: ModelScreen? { snapshot().screen }

    func expandModels() -> Bool {
        guard let button = snapshot().modelSwitch, valid,
            let rect = AXRead.controlFrame(button),
            let point = ButtonPoint(bounds: rect, previous: .zero),
            AXRead.read(button, kAXEnabledAttribute) as? Bool != false
        else { return false }
        let composer = Composer(app, prefs: prefs, map: map)
        return valid && composer.clickModelButton(button, point: point)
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
        guard screen == .models, let focused = focus, insideMenu(focused) else { return false }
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
