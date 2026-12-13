import AppKit

// One reader per explicit Start. Chrome may be behind Sense control, but the
// selected tab, account, document and Chrome window must stay the same.
actor MeetCaptionReader {
    private var chrome: NSRunningApplication?
    private var root: AXUIElement?
    private var source = MeetCaptionSource<AXUIElement>()
    private var misses = 0
    private var previous = [MeetCaption]()

    enum Failure: String, LocalizedError {
        case permission = "Allow Accessibility for Sense control to read Meet captions."
        case window = "Select a Google Meet call in a Chrome window."
        case document = "Select one Meet tab in Chrome and close any side panel."
        case changed = "The Chrome window or Meet tab changed. Start again in the intended call."
        case call = "Select a Google Meet call in progress and turn on captions."
        case busy = "Chrome could not provide the captions. Check the Meet tab and try again."
        case ambiguous = "Multiple caption panels found. Keep one Meet panel open."
        var errorDescription: String? { rawValue }
    }

    func read() async throws -> [MeetCaption] {
        try Task.checkCancellation()
        guard AXIsProcessTrusted() else { throw Failure.permission }
        if chrome == nil {
            let apps = NSRunningApplication.runningApplications(withBundleIdentifier: ChromeMeet.bundle)
            guard apps.count == 1, let app = apps.first else { throw Failure.window }
            chrome = app
            root = ChromeMeet.application(app)
        }
        guard let chrome, !chrome.isTerminated, let root else { throw Failure.changed }

        do {
            let rows = try source.snapshot(
                window: {
                    guard let window = AXRead.element(root, kAXFocusedWindowAttribute)
                        ?? AXRead.element(root, kAXMainWindowAttribute),
                        AXRead.read(window, kAXMinimizedAttribute) as? Bool != true else { throw Failure.window }
                    return window
                },
                address: ChromeMeet.address,
                attribute: { AXRead.read($0, $1) }, frame: AXRead.controlFrame)
            guard AXIsProcessTrusted() else { throw Failure.permission }
            try Task.checkCancellation()
            misses = 0
            previous = rows
            return rows
        } catch let error as Failure {
            guard AXIsProcessTrusted() else { throw Failure.permission }
            // Preserve the current turns through a short repaint. Returning []
            // would end them and duplicate their next in-place corrections.
            guard source.bound, (error == .busy || error == .call), misses < 2 else { throw error }
            misses += 1
            return previous
        }
    }
}

// The AX accessors are injected so tests can exercise the complete scan
// without any permissions, browser or live call.
struct MeetCaptionSource<Node: Hashable> {
    private typealias Failure = MeetCaptionReader.Failure
    private struct Tab: Equatable {
        let window: Node
        let document: Node
        let url: URL
    }
    private struct Turn: Hashable {
        let row: Node
        let speaker: String
    }
    private var tab: Tab?
    private var ids = [Turn: String]()
    var bound: Bool { tab != nil }

    mutating func snapshot(
        window: () throws -> Node, address: (Node) -> URL?,
        attribute: (Node, String) -> Any?, frame: (Node) -> CGRect?
    ) throws -> [MeetCaption] {
        let deadline = ProcessInfo.processInfo.systemUptime + 0.55
        var remaining = 1600
        func visit(_ depth: Int) throws {
            try Task.checkCancellation()
            remaining -= 1
            guard remaining >= 0, depth < 48, ProcessInfo.processInfo.systemUptime < deadline else {
                throw Failure.busy
            }
        }
        func children(_ node: Node) -> [Node] {
            attribute(node, kAXChildrenAttribute) as? [Node] ?? []
        }
        func labels(_ node: Node) -> [String] {
            [kAXTitleAttribute, kAXDescriptionAttribute].compactMap { attribute(node, $0) as? String }
        }

        // Only inspect Chrome's outer window structure here. Do not descend
        // into any document until the active document and URL are verified.
        func selected() throws -> Tab {
            let current = try window()
            if let tab, current != tab.window { throw Failure.changed }
            var docs = Set<Node>()
            func walk(_ node: Node, depth: Int) throws {
                try visit(depth)
                switch attribute(node, kAXRoleAttribute) as? String {
                case "AXWebArea": docs.insert(node)
                case kAXSheetRole, "AXDialog", "AXAlert": throw Failure.document
                case kAXToolbarRole, kAXTabGroupRole, kAXButtonRole, kAXStaticTextRole,
                    kAXTextFieldRole, kAXTextAreaRole, kAXImageRole, "AXLink": return
                default:
                    for child in children(node) { try walk(child, depth: depth + 1) }
                }
            }
            try walk(current, depth: 0)
            guard docs.count == 1, let doc = docs.first else { throw Failure.document }
            guard let url = address(doc), MeetRoom<Node>.isRoom(url) else { throw Failure.changed }
            let selected = Tab(window: current, document: doc, url: url)
            if let tab, selected != tab { throw Failure.changed }
            return selected
        }

        let current = try selected()
        tab = current
        guard let viewport = frame(current.document) else { throw Failure.busy }

        // Meet exposes a named ARIA region. A generic live region, chat log,
        // CC button, embedded document or text mentioning captions cannot opt in.
        var panel: Node?
        var inCall = false
        func locate(_ node: Node, depth: Int) throws {
            try visit(depth)
            let role = attribute(node, kAXRoleAttribute) as? String
            if role == kAXButtonRole || role == kAXPopUpButtonRole || role == "AXMenuButton" {
                if labels(node).contains(where: { MeetControl.identify($0) == .leave }),
                    attribute(node, "AXHidden") as? Bool != true, frame(node)?.intersects(viewport) == true
                { inCall = true }
                return
            }
            guard role == kAXGroupRole || role == kAXScrollAreaRole || role == kAXToolbarRole
                || role == kAXSplitGroupRole else { return }
            let subrole = attribute(node, kAXSubroleAttribute) as? String
            switch subrole {
            case "AXLandmarkRegion", "AXDocumentRegion":
                let names = labels(node).map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
                    .filter { !$0.isEmpty }
                if !names.isEmpty && names.allSatisfy(Self.panelLabels.contains) {
                    guard role == kAXGroupRole, attribute(node, "AXHidden") as? Bool != true,
                        attribute(node, "AXEditable") as? Bool != true,
                        frame(node)?.intersects(viewport) == true else { return }
                    guard panel == nil || panel == node else { throw Failure.ambiguous }
                    panel = node
                    return
                }
            case "AXApplicationLog", "AXApplicationDialog", "AXApplicationAlertDialog",
                "AXDialog", "AXAlertDialog", "AXLandmarkComplementary", "AXApplicationStatus": return
            default: break
            }
            for child in children(node) { try locate(child, depth: depth + 1) }
        }
        for node in children(current.document) { try locate(node, depth: 0) }
        guard inCall else {
            _ = try selected()
            throw Failure.call
        }

        var next = [Turn: String]()
        var result = [MeetCaption]()
        if let panel, let bounds = frame(panel) {
            let clip = viewport.intersection(bounds)
            // Each turn is a header (optional avatar + name) and the mutable
            // utterance. Chromium sometimes flattens the header or the text.
            // Read static text values only inside this one verified region.
            func branch(_ node: Node, depth: Int) throws -> Branch? {
                try visit(depth)
                guard depth < 12, let role = attribute(node, kAXRoleAttribute) as? String,
                    role == kAXStaticTextRole || role == kAXGroupRole || role == kAXRowRole
                        || role == kAXListRole || role == kAXScrollAreaRole,
                    frame(node)?.intersects(clip) == true,
                    attribute(node, "AXHidden") as? Bool != true,
                    attribute(node, "AXEditable") as? Bool != true else { return nil }
                if role == kAXStaticTextRole {
                    guard let value = attribute(node, kAXValueAttribute) as? String else { return nil }
                    let text = value.split(whereSeparator: \.isWhitespace).joined(separator: " ")
                    return text.isEmpty ? nil : Branch(node: node, text: text)
                }
                if let kind = attribute(node, kAXSubroleAttribute) as? String,
                    !["AXApplicationGroup", "AXContentList", "AXListItem", "AXUnknown"].contains(kind)
                { return nil }
                let items = try children(node).suffix(64).compactMap { try branch($0, depth: depth + 1) }
                return items.isEmpty ? nil : Branch(node: node, children: items)
            }
            let rows = try children(panel).suffix(64).compactMap { try branch($0, depth: 0) }
            func append(_ row: Branch) {
                guard row.children.count == 2, let speaker = row.children.first?.singleText,
                    speaker.count <= 100, let text = row.children.last?.singleText else {
                    for child in row.children { append(child) }
                    return
                }
                let key = Turn(row: row.node, speaker: speaker)
                guard next[key] == nil else { return }
                let id = ids[key] ?? UUID().uuidString
                next[key] = id
                result.append(MeetCaption(id: id, speaker: speaker, text: text))
            }
            // When Chromium flattens every turn, use the name node as its
            // stable identifier. An unpaired text fragment is ambiguous.
            if !rows.isEmpty, rows.count.isMultiple(of: 2), rows.allSatisfy({ $0.text != nil }) {
                for i in stride(from: 0, to: rows.count, by: 2) {
                    append(Branch(node: rows[i].node, children: [rows[i], rows[i + 1]]))
                }
            } else {
                for row in rows { append(row) }
            }
        }
        // Chrome can switch tabs or replace the document during a slow read.
        // Discard the entire snapshot in that case, including any partial rows.
        guard try selected() == current else { throw Failure.changed }
        ids = next
        return result
    }

    private static var panelLabels: Set<String> {
        ["captions", "live captions", "closed captions", "translated captions",
         "字幕", "实时字幕", "即時字幕", "翻译字幕", "翻譯字幕"]
    }

    private struct Branch {
        let node: Node
        var text: String?
        var children: [Branch] = []
        var singleText: String? {
            children.count == 1 ? children.first?.singleText : text
        }
    }
}
