import AppKit
import Carbon.HIToolbox

// Read only the active Chrome window. Do not use a global shortcut, the
// address field, a simulated Return, a guessed click position or injected JS.
struct ChromeMeet: MeetMediaTarget {
    static let bundle = "com.google.Chrome"
    typealias Page = MeetRoom<AXUIElement>
    let pid: pid_t
    private let window: AXUIElement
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
        case foreground = "Bring the Meet tab to the front in Google Chrome."
        case window = "No Chrome window found. Open your meeting in Chrome."
        case document = "Select one Meet tab in Chrome and close any side panel."
        case address = "Open a meet.google.com meeting link in the selected tab."
        case blocked = "Dismiss the Chrome or Meet dialog first."
        case busy = "Meet is still loading. Try again."
        case controls = "Meet controls not recognized. Show the controls and try again."
        case previewChanged = "Meet preview or devices changed. Join canceled."
        var errorDescription: String? { rawValue }
    }

    private static func application(_ app: NSRunningApplication) -> AXUIElement {
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 0.12)
        AXUIElementSetAttributeValue(root, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        return root
    }

    // Explicit Overview diagnostic. Chrome can be behind the panel. Return
    // only a summary, never an actionable reference to a background window.
    static func checkTab() throws -> String {
        guard let chrome = NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first
        else { throw Failure.window }
        let root = application(chrome)
        guard let window = AXRead.element(root, kAXFocusedWindowAttribute)
            ?? AXRead.element(root, kAXMainWindowAttribute) else { throw Failure.window }
        return try scan(window).summary
    }

    static func current() throws -> Self {
        guard let app = NSWorkspace.shared.frontmostApplication, app.bundleIdentifier == bundle, app.isActive
        else { throw Failure.foreground }
        let root = application(app)
        guard let window = AXRead.element(root, kAXFocusedWindowAttribute) else { throw Failure.window }
        let page = try scan(window)
        return Self(pid: app.processIdentifier, window: window, app: app, root: root, page: page)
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
        guard foreground, !app.isTerminated else { throw Failure.foreground }
        let fresh = try Self.current()
        guard pid == fresh.pid, window == fresh.window, page.canRefreshMissingJoin(from: fresh.page)
        else { throw Failure.previewChanged }
        return fresh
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
            guard let parent = AXRead.element(node, kAXParentAttribute), parent != window else { break }
            node = parent
        }
        return false
    }

    private var foreground: Bool {
        app.isActive && AXRead.element(root, kAXFocusedWindowAttribute) == window
    }

    private func mediaButton(_ device: MeetDevice) -> Page.Button? {
        guard !app.isTerminated, AXIsProcessTrusted(), Self.address(page.document) == page.url else { return nil }
        if let current = try? Self.scan(window), page.document == current.document,
            page.url == current.url, page.stage == current.stage {
            return control(device, in: current)
        }
        // If the original tab lost focus, only the exact original control is
        // eligible for cleanup. Never send a shortcut to a different tab.
        guard let old = control(device, in: page), belongsToPage(old.node, checkingFocus: false),
            let button = Self.button(old.node), button.enabled,
            device == .mic ? button.kind.isMic : button.kind.isCamera
        else { return nil }
        return button
    }

    func readState(_ device: MeetDevice) -> Bool? {
        mediaButton(device).map(isOn)
    }

    func setDevice(_ device: MeetDevice, on: Bool, restoring: Bool) -> Bool {
        let button: Page.Button
        if restoring {
            guard !on, initialState(device) == false, let original = mediaButton(device) else { return false }
            button = original
        } else {
            guard foreground, let current = try? Self.scan(window),
                page.stillTargets(current, action: device.action), let verified = control(device, in: current)
            else { return false }
            button = verified
        }
        let focused = AXRead.element(root, kAXFocusedUIElementAttribute)
        let useShortcut = foreground && focused.map { belongsToPage($0, checkingFocus: true) } == true
            && belongsToPage(button.node, checkingFocus: false)
        guard isOn(button) != on, Self.button(button.node) == button,
            Self.address(page.document) == page.url, restoring || foreground else { return false }
        if useShortcut, foreground, AXRead.element(root, kAXFocusedUIElementAttribute) == focused {
            return device.shortcut.stroke.post(to: pid)
        }
        // Only a targeted press is safe when the page does not own keyboard focus.
        return AXUIElementPerformAction(button.node, kAXPressAction as CFString) == .success
    }

    func perform(_ action: PadAction, onJoin: () -> Void = {}) -> String {
        guard action == .meetCheck || action == .meetJoin else { return "No Meet action." }
        if case .blocked(let reason) = page.plan(action) { return reason }
        guard foreground, !app.isTerminated else { return Failure.foreground.rawValue }
        let current: Page
        do { current = try Self.scan(window) }
        catch { return error.localizedDescription }
        guard page.stillTargets(current, action: action), foreground, Self.address(current.document) == page.url
        else { return "Meet tab or controls changed. Nothing pressed." }

        switch current.plan(action) {
        case .blocked(let reason): return reason
        case .showMeter(let mic):
            guard AXUIElementSetAttributeValue(mic.node, kAXFocusedAttribute as CFString, kCFBooleanTrue) == .success
            else { return "Check the microphone meter in Meet." }
            return "Speak and watch the microphone bars in Meet."
        case .press(let button):
            if action == .meetJoin {
                guard activateJoin(button)
                else { return "Chrome could not press Join. Check the Meet preview." }
                onJoin()
                return button.kind == .request ? "Asked to join. Check Meet for admission." : "Joining Google Meet…"
            }
            guard Self.button(button.node) == button, foreground,
                AXUIElementPerformAction(button.node, kAXPressAction as CFString) == .success
            else { return "Meet control unavailable. Check Chrome." }
            return "Check the selected microphone in Meet’s audio controls."
        }
    }

    private func activateJoin(_ button: Page.Button) -> Bool {
        let node = button.node
        guard button.kind.isJoin, foreground, belongsToPage(node, checkingFocus: false) else { return false }
        // Activate a native button with Space only when Chrome confirms that
        // this exact button owns keyboard focus. Otherwise press it via AX.
        let focused = AXRead.read(node, kAXRoleAttribute) as? String == kAXButtonRole
            && AXUIElementSetAttributeValue(node, kAXFocusedAttribute as CFString, kCFBooleanTrue) == .success
        guard let latest = Self.button(node), latest.enabled, latest.kind == button.kind,
            Self.address(page.document) == page.url, foreground else { return false }
        if focused, AXRead.element(root, kAXFocusedUIElementAttribute) == node {
            return KeyStroke(kVK_Space).post(to: pid)
        }
        return AXUIElementPerformAction(node, kAXPressAction as CFString) == .success
    }

    // Sending the action is not proof of admission. Never repeat it
    // if admission is slow or the host has to approve the request.
    func joinFeedback() -> String? {
        guard foreground, !app.isTerminated, AXIsProcessTrusted() else { return nil }
        let after = try? Self.scan(window)
        return foreground ? page.joinFeedback(after) : nil
    }

    private static func address(_ node: AXUIElement) -> URL? {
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

    private static func scan(_ window: AXUIElement) throws -> Page {
        let deadline = ProcessInfo.processInfo.systemUptime + 0.45
        var visited = Set<AXUIElement>()
        var documents = [AXUIElement]()
        var buttons = [Page.Button]()
        var failure: Failure?
        func walk(_ node: AXUIElement, inPage: Bool, depth: Int) {
            guard failure == nil, visited.insert(node).inserted else { return }
            guard depth < 48, visited.count <= 900, ProcessInfo.processInfo.systemUptime < deadline
            else {
                failure = .busy
                return
            }
            let role = AXRead.read(node, kAXRoleAttribute) as? String
            if role == "AXWebArea" {
                guard !inPage else { return }  // Ignore embedded frames.
                documents.append(node)
                return
            }
            if role == kAXSheetRole || role == "AXDialog" || role == "AXAlert" {
                failure = .blocked
                return
            }
            if role == kAXButtonRole || role == "AXMenuButton" || role == kAXPopUpButtonRole
                || role == kAXCheckBoxRole || role == "AXSwitch"
            {
                if inPage, let item = button(node) { buttons.append(item) }
                return
            }
            if role == kAXToolbarRole || role == kAXTabGroupRole || role == kAXStaticTextRole
                || role == kAXImageRole || role == kAXTextAreaRole || role == kAXTextFieldRole
                || role == "AXLink"
            {
                return
            }
            if inPage, let subrole = AXRead.read(node, kAXSubroleAttribute) as? String,
                ["AXDialog", "AXAlertDialog"].contains(subrole)
            {
                failure = .blocked
                return
            }
            guard let children = AXRead.read(node, kAXChildrenAttribute) as? [AXUIElement] else { return }
            for child in children {
                walk(child, inPage: inPage, depth: depth + 1)
                if failure != nil { return }
            }
        }
        walk(window, inPage: false, depth: 0)
        if let failure { throw failure }
        guard documents.count == 1, let doc = documents.first else { throw Failure.document }
        guard let url = address(doc), Page.isRoom(url) else { throw Failure.address }
        guard let children = AXRead.read(doc, kAXChildrenAttribute) as? [AXUIElement] else { throw Failure.busy }
        for child in children { walk(child, inPage: true, depth: 0) }
        if let failure { throw failure }
        guard address(doc) == url else { throw Failure.busy }
        guard let page = Page(document: doc, url: url, buttons: buttons) else { throw Failure.controls }
        return page
    }
}
