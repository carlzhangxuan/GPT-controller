import AppKit

// Read only the active Chrome window. Do not use a global shortcut, the
// address field, a simulated Return, a guessed click position or injected JS.
struct ChromeMeet {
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
        if case .blocked(let reason) = page.plan(action) { return reason }
        return nil
    }

    func perform(_ action: PadAction) -> String {
        guard app.isActive, !app.isTerminated, AXRead.element(root, kAXFocusedWindowAttribute) == window,
            let current = try? Self.scan(window), page.stillTargets(current, action: action),
            app.isActive, AXRead.element(root, kAXFocusedWindowAttribute) == window,
            Self.address(current.document) == page.url
        else { return "Meet tab or controls changed. Nothing pressed." }

        switch current.plan(action) {
        case .blocked(let reason): return reason
        case .showMeter(let mic):
            guard AXUIElementSetAttributeValue(mic.node, kAXFocusedAttribute as CFString, kCFBooleanTrue) == .success
            else { return "Check the microphone meter in Meet." }
            return "Speak and watch the microphone bars in Meet."
        case .press(let button):
            guard Self.button(button.node) == button, app.isActive,
                AXUIElementPerformAction(button.node, kAXPressAction as CFString) == .success
            else { return "Meet control unavailable. Check Chrome." }
            switch action {
            case .meetMic: return "Microphone toggle requested. Check Meet."
            case .meetCamera: return "Camera toggle requested. Check Meet."
            case .meetCheck: return "Check the selected microphone in Meet’s audio controls."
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
