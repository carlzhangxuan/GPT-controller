import AppKit

// Read only the active Chrome window. Do not use a global shortcut, the
// address field, a simulated Return, a guessed click position or injected JS.
struct ChromeMeet {
    static let bundle = "com.google.Chrome"
    typealias Page = MeetPreview<AXUIElement>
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

    static func current() -> Self? {
        guard let app = NSWorkspace.shared.frontmostApplication, app.bundleIdentifier == bundle, app.isActive
        else { return nil }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 0.12)
        AXUIElementSetAttributeValue(root, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        guard let window = AXRead.element(root, kAXFocusedWindowAttribute),
            let page = scan(window)
        else { return nil }
        return Self(pid: app.processIdentifier, window: window, app: app, root: root, page: page)
    }

    func unavailable(_ action: PadAction) -> String? {
        if case .blocked(let reason) = page.plan(action) { return reason }
        return nil
    }

    func perform(_ action: PadAction) -> String {
        guard app.isActive, !app.isTerminated, AXRead.element(root, kAXFocusedWindowAttribute) == window,
            let current = Self.scan(window), page.stillTargets(current, action: action),
            app.isActive, AXRead.element(root, kAXFocusedWindowAttribute) == window,
            let url = Self.address(current.document), Page.isRoom(url), url.path == page.room
        else { return "Meet preview changed. Nothing pressed." }

        switch current.plan(action) {
        case .blocked(let reason): return reason
        case .showMeter(let mic):
            AXUIElementSetAttributeValue(mic.node, kAXFocusedAttribute as CFString, kCFBooleanTrue)
            return "Speak and watch the microphone bars in Meet."
        case .press(let button):
            guard Self.button(button.node) == button, app.isActive,
                AXUIElementPerformAction(button.node, kAXPressAction as CFString) == .success
            else { return "Meet control unavailable. Check Chrome." }
            switch action {
            case .meetMic: return "Microphone toggle requested. Check the Meet preview."
            case .meetCamera: return "Camera toggle requested. Check the Meet preview."
            case .meetCheck: return "Speak and watch the microphone bars in Meet."
            case .meetJoin: return "Join requested. Check Google Meet."
            default: return "No Meet action."
            }
        }
    }

    private static func address(_ node: AXUIElement) -> URL? {
        let value = AXRead.read(node, kAXURLAttribute)
        if let url = value as? URL { return url }
        return (value as? String).flatMap(URL.init(string:))
    }

    private static func button(_ node: AXUIElement) -> Page.Button? {
        let labels = [kAXDescriptionAttribute, kAXTitleAttribute, kAXHelpAttribute]
            .compactMap { AXRead.read(node, $0) as? String }
        let roles = labels.compactMap(MeetControl.identify)
        guard let kind = roles.first, roles.allSatisfy({ $0 == kind }),
            AXRead.read(node, "AXHidden") as? Bool != true,
            AXRead.controlFrame(node) != nil
        else { return nil }
        return .init(node: node, kind: kind, enabled: AXRead.read(node, kAXEnabledAttribute) as? Bool == true)
    }

    private static func scan(_ window: AXUIElement) -> Page? {
        let deadline = ProcessInfo.processInfo.systemUptime + 0.45
        var visited = Set<AXUIElement>()
        var documents = [AXUIElement]()
        var buttons = [Page.Button]()
        var invalid = false
        func walk(_ node: AXUIElement, inPage: Bool, depth: Int) {
            guard !invalid, visited.insert(node).inserted else { return }
            guard depth < 48, visited.count <= 900, ProcessInfo.processInfo.systemUptime < deadline
            else {
                invalid = true
                return
            }
            let role = AXRead.read(node, kAXRoleAttribute) as? String
            if role == "AXWebArea" {
                guard !inPage else { return }  // Ignore embedded frames.
                documents.append(node)
                return
            }
            if role == kAXSheetRole || role == "AXDialog" || role == "AXAlert" {
                invalid = true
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
                invalid = true
                return
            }
            guard let children = AXRead.read(node, kAXChildrenAttribute) as? [AXUIElement] else { return }
            for child in children {
                walk(child, inPage: inPage, depth: depth + 1)
                if invalid { return }
            }
        }
        walk(window, inPage: false, depth: 0)
        guard !invalid, documents.count == 1, let doc = documents.first,
            let url = address(doc), Page.isRoom(url),
            let children = AXRead.read(doc, kAXChildrenAttribute) as? [AXUIElement]
        else { return nil }
        for child in children { walk(child, inPage: true, depth: 0) }
        guard !invalid, address(doc) == url else { return nil }
        return Page(document: doc, url: url, buttons: buttons)
    }
}
