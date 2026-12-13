import AppKit
import Carbon.HIToolbox

// Use only the selected Chrome tab. When the Sense control panel owns
// keyboard focus, use targeted AX actions without activating the browser.
struct ChromeMeet: MeetMediaTarget {
    static let bundle = "com.google.Chrome"
    static let panelIdentifier = NSUserInterfaceItemIdentifier("SenseControl.MainPanel")
    typealias Page = MeetRoom<AXUIElement>
    let identity: MeetTabIdentity
    var pid: pid_t { identity.pid }
    private let origin: MeetControlFocus
    private let app: NSRunningApplication
    private let root: AXUIElement
    private let page: Page

    static func openHome() -> Bool {
        guard let chrome = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle),
            let home = URL(string: "https://meet.google.com/")
        else { return false }
        NSWorkspace.shared.open(
            [home], withApplicationAt: chrome, configuration: NSWorkspace.OpenConfiguration())
        return true
    }

    enum Failure: String, LocalizedError {
        case foreground = "Bring Chrome or the Sense control panel to the front."
        case window = "Select a visible Chrome window with your Meet tab."
        case changed = "The selected Meet tab changed. Check the window and meeting."
        case accessibility = "Allow Accessibility for Sense control."
        case noPage = "Bring the Meet tab to the front in a regular Chrome window."
        case document = "Multiple pages visible. Close side panels or split views in Chrome."
        case address = "Open a meet.google.com meeting link in the selected tab."
        case blocked = "Dismiss the Chrome or Meet dialog first."
        case busy = "Meet is still loading. Try again."
        case controls = "Meet controls not recognized. Show the controls and try again."
        case previewChanged = "Meet preview or devices changed. Join canceled."
        var errorDescription: String? { rawValue }
    }

    static func application(_ app: NSRunningApplication) -> AXUIElement {
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 0.12)
        AXUIElementSetAttributeValue(root, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        return root
    }

    static func selectedWindow(_ root: AXUIElement) throws -> AXUIElement {
        try selectedWindow(focused: AXRead.element(root, kAXFocusedWindowAttribute),
            main: AXRead.element(root, kAXMainWindowAttribute)) {
            AXRead.read($0, kAXMinimizedAttribute) as? Bool == true
        }
    }

    // Never search other windows for a Meet tab. Main is a fallback only
    // when Chrome does not expose a focused window while inactive.
    static func selectedWindow<Node>(focused: Node?, main: @autoclosure () -> Node?,
        minimized: (Node) -> Bool) throws -> Node {
        guard let window = focused ?? main(), !minimized(window) else { throw Failure.window }
        return window
    }

    private static func focus(_ app: NSRunningApplication) -> MeetControlFocus {
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let sense = ProcessInfo.processInfo.processIdentifier
        let visible = front == sense && Thread.isMainThread && MainActor.assumeIsolated {
            guard let application = NSApp, application.isActive, application.modalWindow == nil,
                let panel = application.keyWindow, panel.identifier == panelIdentifier,
                panel.isVisible, !panel.isMiniaturized, panel.attachedSheet == nil
            else { return false }
            return true
        }
        return MeetControlFocus(frontmost: front, chrome: app.processIdentifier,
            chromeActive: app.isActive, sense: sense, panelVisible: visible)
    }

    // Read-only diagnostics can also be requested from a background task.
    static func checkTab(expected: MeetTabIdentity? = nil) throws -> String {
        try inspect(expected: expected, diagnostics: true).page.summary
    }

    static func current(expected: MeetTabIdentity? = nil) throws -> Self {
        try inspect(expected: expected, diagnostics: false)
    }

    private static func inspect(expected: MeetTabIdentity?, diagnostics: Bool) throws -> Self {
        guard AXIsProcessTrusted() else { throw Failure.accessibility }
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: bundle)
        guard apps.count == 1, let app = apps.first, !app.isTerminated else { throw Failure.window }
        let origin = focus(app)
        guard diagnostics || origin != .other else { throw Failure.foreground }
        let root = application(app)
        let tab = try selection(root, pid: app.processIdentifier, expected: expected)
        let page = try scan(tab)
        let result = Self(identity: tab, origin: origin, app: app, root: root, page: page)
        guard result.selected else { throw Failure.changed }
        guard diagnostics || focus(app) != .other else { throw Failure.foreground }
        return result
    }

    func unavailable(_ action: PadAction) -> String? {
        if action == .meetJoin && page.missingJoin { return nil }
        if case .blocked(let reason) = page.plan(action) { return reason }
        return nil
    }

    // Only a completed hold can refresh a missing button. The returned
    // snapshot is checked once more by perform before any activation.
    func preparedJoin() throws -> Self {
        guard page.missingJoin else { return self }
        guard selected, Self.focus(app) != .other else { throw Failure.changed }
        let fresh = try Self.scan(identity)
        guard page.canRefreshMissingJoin(from: fresh), selected else { throw Failure.previewChanged }
        return Self(identity: identity, origin: origin, app: app, root: root, page: fresh)
    }

    private func control(_ device: MeetDevice, in room: Page) -> Page.Button? {
        guard case .press(let button) = room.plan(device.action) else { return nil }
        return button
    }

    private func isOn(_ button: Page.Button) -> Bool {
        button.kind == .micOn || button.kind == .cameraOn
    }

    func initialState(_ device: MeetDevice) -> Bool? {
        control(device, in: page).map(isOn)
    }

    // Do not use shortcuts when Chrome has focus in its address bar, a dialog
    // or a text editor. Outside the Meet page, Cmd+D can add a bookmark.
    private func belongsToPage(_ element: AXUIElement, checkingFocus: Bool) -> Bool {
        var node = element
        for _ in 0..<48 {
            if node == page.document { return true }
            if checkingFocus {
                let role = AXRead.read(node, kAXRoleAttribute) as? String ?? ""
                if ["AXTextField", "AXTextArea", "AXComboBox", "AXDialog", "AXSheet", "AXWebArea"].contains(role)
                    || AXRead.read(node, "AXEditable") as? Bool == true { return false }
            }
            guard let parent = AXRead.element(node, kAXParentAttribute), parent != identity.window else { break }
            node = parent
        }
        return false
    }

    private var selected: Bool {
        guard !app.isTerminated, AXIsProcessTrusted() else { return false }
        return (try? Self.selection(root, pid: pid, expected: identity)) != nil
    }

    private func route(_ button: Page.Button, keyboardSafe: Bool = false, restoring: Bool = false)
        -> MeetControlFocus.Route?
    {
        guard belongsToPage(button.node, checkingFocus: false), selected,
            let live = Self.button(button.node), live.enabled, live.kind == button.kind,
            Self.address(identity.document) == identity.url else { return nil }
        return Self.focus(app).route(from: origin, keyboardSafe: keyboardSafe, restoring: restoring)
    }

    // A trigger release can arrive after a tab switch. In that case only
    // the exact original, still attached, now-on control can be pressed off.
    // Never look up a replacement or send a keystroke for this cleanup.
    private func originalControl(_ device: MeetDevice) -> Page.Button? {
        guard !app.isTerminated, AXIsProcessTrusted(), initialState(device) == false,
            let old = control(device, in: page), belongsToPage(old.node, checkingFocus: false),
            let button = Self.button(old.node), button.enabled,
            device == .mic ? button.kind.isMic : button.kind.isCamera,
            Self.address(identity.document) == identity.url else { return nil }
        return button
    }

    func readState(_ device: MeetDevice) -> Bool? {
        if selected, let current = try? Self.scan(identity), current.stage == page.stage, selected {
            return control(device, in: current).map(isOn)
        }
        return originalControl(device).map(isOn)
    }

    func setDevice(_ device: MeetDevice, on: Bool, restoring: Bool) -> Bool {
        if restoring {
            guard !on, initialState(device) == false else { return false }
            if !selected, let button = originalControl(device), isOn(button) {
                return AXUIElementPerformAction(button.node, kAXPressAction as CFString) == .success
            }
        }
        guard selected, let current = try? Self.scan(identity), page.stage == current.stage,
            restoring || page.stillTargets(current, action: device.action),
            let button = control(device, in: current), isOn(button) != on else { return false }
        let focused = origin == .chrome && Self.focus(app) == .chrome
            ? AXRead.element(root, kAXFocusedUIElementAttribute) : nil
        let safe = focused.map { belongsToPage($0, checkingFocus: true) } == true
        guard let delivery = route(button, keyboardSafe: safe, restoring: restoring) else { return false }
        if delivery == .shortcut {
            guard AXRead.element(root, kAXFocusedUIElementAttribute) == focused else { return false }
            return device.shortcut.stroke.post(to: pid)
        }
        return AXUIElementPerformAction(button.node, kAXPressAction as CFString) == .success
    }

    func perform(_ action: PadAction, onJoin: () -> Void = {}) -> String {
        guard action == .meetCheck || action == .meetJoin else { return "No Meet action." }
        if case .blocked(let reason) = page.plan(action) { return reason }
        guard selected, Self.focus(app) != .other else { return Failure.changed.rawValue }
        let current: Page
        do { current = try Self.scan(identity) }
        catch { return error.localizedDescription }
        guard page.stillTargets(current, action: action)
        else { return "Meet tab or controls changed. Nothing pressed." }

        switch current.plan(action) {
        case .blocked(let reason): return reason
        case .showMeter(let mic):
            guard route(mic, keyboardSafe: true) == .shortcut,
                AXUIElementSetAttributeValue(mic.node, kAXFocusedAttribute as CFString, kCFBooleanTrue) == .success
            else { return "Check the microphone meter in Meet." }
            return "Speak and watch the microphone bars in Meet."
        case .press(let button):
            if action == .meetJoin {
                guard activateJoin(button)
                else { return "Chrome could not press Join. Check the Meet preview." }
                onJoin()
                return button.kind == .request ? "Asked to join. Check Meet for admission." : "Joining Google Meet…"
            }
            guard route(button) == .press,
                AXUIElementPerformAction(button.node, kAXPressAction as CFString) == .success
            else { return "Meet control unavailable. Check Chrome." }
            return "Check the selected microphone in Meet’s audio controls."
        }
    }

    private func activateJoin(_ button: Page.Button) -> Bool {
        let node = button.node
        guard button.kind.isJoin, let delivery = route(button, keyboardSafe: true) else { return false }
        if delivery == .press {
            return AXUIElementPerformAction(node, kAXPressAction as CFString) == .success
        }
        // Never move keyboard focus in a background window.
        let focused = AXRead.read(node, kAXRoleAttribute) as? String == kAXButtonRole
            && Self.focus(app) == .chrome
            && AXUIElementSetAttributeValue(node, kAXFocusedAttribute as CFString, kCFBooleanTrue) == .success
        guard let final = route(button, keyboardSafe: focused) else { return false }
        if final == .shortcut, AXRead.element(root, kAXFocusedUIElementAttribute) == node {
            return KeyStroke(kVK_Space).post(to: pid)
        }
        return AXUIElementPerformAction(node, kAXPressAction as CFString) == .success
    }

    // Sending the action is not proof of admission. Never repeat it
    // if admission is slow or the host has to approve the request.
    func joinFeedback() -> String? {
        guard selected, Self.focus(app) != .other else { return nil }
        let after = try? Self.scan(identity)
        return selected && Self.focus(app) != .other ? page.joinFeedback(after) : nil
    }

    static func address(_ node: AXUIElement) -> URL? {
        let value = AXRead.read(node, kAXURLAttribute)
        if let url = value as? URL { return url }
        return (value as? String).flatMap(URL.init(string:))
    }

    private static func button(_ node: AXUIElement) -> Page.Button? {
        let names = [kAXDescriptionAttribute, kAXTitleAttribute]
            .compactMap { AXRead.read(node, $0) as? String }
        let help = AXRead.read(node, kAXHelpAttribute) as? String
        let kind = MeetControl.buttonKind(names: names, help: help) {
            guard AXRead.read(node, kAXRoleAttribute) as? String == kAXButtonRole else { return [] }
            let value = AXRead.read(node, kAXValueAttribute) as? String
            return [value, staticLabel(node)].compactMap { $0 }
        }
        guard let kind,
            AXRead.read(node, "AXHidden") as? Bool != true,
            let frame = AXRead.controlFrame(node)
        else { return nil }
        return .init(node: node, kind: kind, enabled: AXRead.read(node, kAXEnabledAttribute) as? Bool == true,
            joinFrame: kind.isJoin ? frame : nil)
    }

    // Read only an unnamed button's short, static caption. Reject compound
    // controls rather than selecting a single matching fragment.
    private static func staticLabel(_ node: AXUIElement, depth: Int = 0) -> String? {
        guard depth < 3, let children = AXRead.read(node, kAXChildrenAttribute) as? [AXUIElement],
            (1...4).contains(children.count) else { return nil }
        var parts = [String]()
        for child in children {
            switch AXRead.read(child, kAXRoleAttribute) as? String {
            case kAXStaticTextRole:
                guard let text = AXRead.read(child, kAXValueAttribute) as? String else { return nil }
                parts.append(text)
            case kAXGroupRole where children.count == 1:
                return staticLabel(child, depth: depth + 1)
            default: return nil
            }
        }
        return parts.joined(separator: " ")
    }

    private static func selection(_ root: AXUIElement, pid: pid_t, expected: MeetTabIdentity?) throws
        -> MeetTabIdentity
    {
        let window = try selectedWindow(root)
        if let expected, expected.pid != pid || expected.window != window { throw Failure.changed }
        var documents = [AXUIElement]()
        try walk(window, inPage: false) { documents.append($0) }
        guard let document = documents.first else { throw Failure.noPage }
        guard documents.count == 1 else { throw Failure.document }
        guard let url = address(document), Page.isRoom(url) else { throw Failure.address }
        let selected = MeetTabIdentity(pid: pid, window: window, document: document, url: url)
        guard selected.matches(expected), try selectedWindow(root) == window else { throw Failure.changed }
        return selected
    }

    private static func scan(_ tab: MeetTabIdentity) throws -> Page {
        var buttons = [Page.Button]()
        try walk(tab.document, inPage: true) { node in
            if let item = button(node) { buttons.append(item) }
        }
        guard address(tab.document) == tab.url else { throw Failure.changed }
        guard let page = Page(document: tab.document, url: tab.url, buttons: buttons) else { throw Failure.controls }
        return page
    }

    // Caption history can contain thousands of nodes. Neither speech nor
    // chat should contribute a device, admission or call-status control.
    static func skipsRegion(role: String?, subrole: String?, labels: () -> [String]) -> Bool {
        if subrole == "AXApplicationLog" || subrole == "AXLandmarkComplementary" { return true }
        guard role == "AXRegion" || subrole == "AXLandmarkRegion" || subrole == "AXDocumentRegion"
        else { return false }
        typealias Captions = MeetCaptionSource<AXUIElement>
        return labels().map(Captions.normalized).contains {
            Captions.panelLabels.contains($0) || ["in-call messages", "meeting chat", "会议聊天", "會議聊天"].contains($0)
        }
    }

    // A selection check only walks the browser shell. Never search another
    // tab's controls just to discover that the document changed.
    private static func walk(_ root: AXUIElement, inPage: Bool, found: (AXUIElement) -> Void) throws {
        let deadline = ProcessInfo.processInfo.systemUptime + 0.45
        var visited = Set<AXUIElement>()
        var failure: Failure?
        func visit(_ node: AXUIElement, depth: Int) {
            guard failure == nil, visited.insert(node).inserted else { return }
            guard depth < 48, visited.count <= 900, ProcessInfo.processInfo.systemUptime < deadline
            else {
                failure = .busy
                return
            }
            let role = AXRead.read(node, kAXRoleAttribute) as? String
            if role == "AXWebArea" {
                guard !inPage else { return }  // Ignore embedded frames.
                found(node)
                return
            }
            if role == kAXSheetRole || role == "AXDialog" || role == "AXAlert" {
                failure = .blocked
                return
            }
            if role == kAXButtonRole || role == "AXMenuButton" || role == kAXPopUpButtonRole
                || role == kAXCheckBoxRole || role == "AXSwitch"
            {
                if inPage { found(node) }
                return
            }
            if (!inPage && role == kAXToolbarRole) || role == kAXTabGroupRole || role == kAXStaticTextRole
                || role == kAXImageRole || role == kAXTextAreaRole || role == kAXTextFieldRole
                || role == "AXLink"
            {
                return
            }
            if inPage {
                let subrole = AXRead.read(node, kAXSubroleAttribute) as? String
                if ["AXDialog", "AXAlertDialog", "AXApplicationDialog", "AXApplicationAlertDialog"].contains(subrole) {
                    failure = .blocked
                    return
                }
                if skipsRegion(role: role, subrole: subrole, labels: {
                    [kAXTitleAttribute, kAXDescriptionAttribute].compactMap { AXRead.read(node, $0) as? String }
                }) { return }
            }
            guard let children = AXRead.read(node, kAXChildrenAttribute) as? [AXUIElement] else { return }
            for child in children {
                visit(child, depth: depth + 1)
                if failure != nil { return }
            }
        }
        if inPage {
            guard let children = AXRead.read(root, kAXChildrenAttribute) as? [AXUIElement] else { throw Failure.busy }
            for child in children { visit(child, depth: 0) }
        } else {
            visit(root, depth: 0)
        }
        if let failure { throw failure }
    }
}
