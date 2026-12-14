import AppKit

struct MeetReadiness: Equatable, Sendable {
    enum Stage: Equatable, Sendable { case preview, captionsOff, captionsUnknown, unavailable, ready }
    let identity: MeetTabIdentity
    let stage: Stage
    let microphoneOn: Bool?

    init(identity: MeetTabIdentity, stage: Stage, microphoneOn: Bool? = nil) {
        self.identity = identity
        self.stage = stage
        self.microphoneOn = stage == .unavailable ? nil : microphoneOn
    }
}

// One reader per explicit Start. Chrome may be behind Sense control, but the
// selected tab, account, document and Chrome window must stay the same.
actor MeetCaptionReader {
    private let expectedPID: pid_t?
    private var chrome: NSRunningApplication?
    private var root: AXUIElement?
    private var source: MeetCaptionSource<AXUIElement>
    private var misses = 0
    private var previous: [MeetCaption]?

    init(expected: MeetTabIdentity? = nil) {
        expectedPID = expected?.pid
        source = MeetCaptionSource(expected: expected.map {
            .init(window: $0.window, document: $0.document, url: $0.url)
        })
    }

    enum Failure: String, LocalizedError {
        case permission = "Allow Accessibility for Sense control to read Meet captions."
        case chrome = "Open Google Chrome and select your Meet tab."
        case window = "Select a single Google Chrome window with your Meet tab."
        case noPage = "Bring the Meet tab to the front in a regular Chrome window."
        case blocked = "Dismiss the Chrome dialog and select the Meet tab."
        case document = "Multiple pages visible. Close side panels or split views in Chrome."
        case address = "Select a meet.google.com meeting link in Chrome."
        case changed = "The Chrome window or Meet tab changed. Start again in the intended call."
        case preview = "Join the meeting in Chrome before starting captions."
        case call = "Cannot verify an active call. Show the Meet controls and try again."
        case captionsOff = "Captions are off. Turn on CC in Meet, then start again."
        case unavailable = "Cannot confirm the caption state. Check CC and the captions panel in Meet."
        case structure = "Cannot recognize speaker and caption rows. Check the captions panel in Meet."
        case busy = "Chrome could not provide the captions. Check the Meet tab and try again."
        case ambiguous = "Multiple caption panels found. Keep one Meet panel open."
        var errorDescription: String? { rawValue }
    }

    // A probe always examines the current selection. It never retains a reader
    // or walks into the captions panel. Start binds a separate reader to its result.
    static func probe() async throws -> MeetReadiness {
        try await MeetCaptionReader().readiness()
    }

    private func connection() throws -> (pid_t, AXUIElement) {
        try Task.checkCancellation()
        guard AXIsProcessTrusted() else { throw Failure.permission }
        if chrome == nil {
            let apps = NSRunningApplication.runningApplications(withBundleIdentifier: ChromeMeet.bundle)
            guard let app = apps.first else { throw Failure.chrome }
            guard apps.count == 1 else { throw Failure.window }
            if let expectedPID, app.processIdentifier != expectedPID { throw Failure.changed }
            chrome = app
            root = ChromeMeet.application(app)
        }
        guard let chrome, !chrome.isTerminated, let root else { throw Failure.changed }
        return (chrome.processIdentifier, root)
    }

    private func readiness() throws -> MeetReadiness {
        let (pid, root) = try connection()
        let result = try source.scan(
            capture: false, window: { try ChromeMeet.selectedWindow(root) },
            address: ChromeMeet.address, attribute: { AXRead.read($0, $1) }, frame: AXRead.controlFrame)
        try Task.checkCancellation()
        guard AXIsProcessTrusted() else { throw Failure.permission }
        let tab = result.tab
        return MeetReadiness(
            identity: MeetTabIdentity(pid: pid, window: tab.window, document: tab.document, url: tab.url),
            stage: result.stage, microphoneOn: result.microphoneOn)
    }

    func read() async throws -> [MeetCaption] {
        let (_, root) = try connection()
        do {
            var next = source
            let rows = try next.snapshot(
                window: { try ChromeMeet.selectedWindow(root) },
                address: ChromeMeet.address,
                attribute: { AXRead.read($0, $1) }, frame: AXRead.controlFrame)
            guard AXIsProcessTrusted() else { throw Failure.permission }
            try Task.checkCancellation()
            // A single blank repaint must not retire every on-screen turn.
            if rows.isEmpty, let previous, !previous.isEmpty, misses == 0 {
                misses += 1
                return previous
            }
            source = next
            misses = 0
            previous = rows
            return rows
        } catch let error as Failure {
            guard AXIsProcessTrusted() else { throw Failure.permission }
            // Preserve the current turns through a short repaint. Returning []
            // would end them and duplicate their next in-place corrections.
            guard let previous, [.busy, .call, .unavailable, .structure].contains(error), misses < 2
            else { throw error }
            misses += 1
            return previous
        }
    }
}

// The AX accessors are injected so tests can exercise the complete scan
// without any permissions, browser or live call.
struct MeetCaptionSource<Node: Hashable> {
    private typealias Failure = MeetCaptionReader.Failure
    struct Tab: Equatable {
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
    init(expected: Tab? = nil) { tab = expected }

    mutating func snapshot(
        window: () throws -> Node, address: (Node) -> URL?,
        attribute: (Node, String) -> Any?, frame: (Node) -> CGRect?
    ) throws -> [MeetCaption] {
        try scan(capture: true, window: window, address: address, attribute: attribute, frame: frame).rows
    }

    mutating func scan(
        capture: Bool, window: () throws -> Node, address: (Node) -> URL?,
        attribute: (Node, String) -> Any?, frame: (Node) -> CGRect?
    ) throws -> (tab: Tab, stage: MeetReadiness.Stage, rows: [MeetCaption], microphoneOn: Bool?) {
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
                case kAXSheetRole, "AXDialog", "AXAlert": throw Failure.blocked
                case kAXToolbarRole, kAXTabGroupRole, kAXButtonRole, kAXStaticTextRole,
                    kAXTextFieldRole, kAXTextAreaRole, kAXImageRole, "AXLink": return
                default:
                    for child in children(node) { try walk(child, depth: depth + 1) }
                }
            }
            try walk(current, depth: 0)
            guard let doc = docs.first else { throw Failure.noPage }
            guard docs.count == 1 else { throw Failure.document }
            guard let url = address(doc), MeetRoom<Node>.isRoom(url)
            else { throw tab == nil ? Failure.address : Failure.changed }
            let selected = Tab(window: current, document: doc, url: url)
            if let tab, selected != tab { throw Failure.changed }
            return selected
        }

        let current = try selected()
        if capture { tab = current }
        guard let viewport = frame(current.document) else { throw Failure.busy }

        // Meet exposes a named ARIA region. A generic live region, chat log,
        // CC button, embedded document or text mentioning captions cannot opt in.
        var panel: Node?
        var signals = Set<Signal>()
        var roomMarkers = 0
        var microphones = [(on: Bool?, inControls: Bool)]()
        let excluded = Self.excluded
        let captionLabels = Self.panelLabels
        func panelStillVisible(_ node: Node) -> Bool {
            let role = attribute(node, kAXRoleAttribute) as? String
            let kind = attribute(node, kAXSubroleAttribute) as? String
            let names = labels(node).map(Self.normalized).filter { !$0.isEmpty }
            return (role == kAXGroupRole || role == kAXScrollAreaRole || role == "AXRegion")
                && (role == "AXRegion" || kind == "AXLandmarkRegion" || kind == "AXDocumentRegion")
                && !excluded.contains(kind ?? "") && !names.isEmpty && names.allSatisfy(captionLabels.contains)
                && attribute(node, "AXHidden") as? Bool != true && attribute(node, "AXEditable") as? Bool != true
        }
        func locate(_ node: Node, depth: Int, inControls: Bool = false) throws {
            try visit(depth)
            let role = attribute(node, kAXRoleAttribute) as? String
            if role == kAXButtonRole || role == kAXPopUpButtonRole || role == "AXMenuButton"
                || role == kAXCheckBoxRole || role == "AXSwitch" {
                let names = labels(node).map(Self.normalized).filter { !$0.isEmpty }
                var markers = names.compactMap(Self.signal)
                let help = (attribute(node, kAXHelpAttribute) as? String).map(Self.normalized)
                if let help, let marker = Self.signal(help) { markers.append(marker) }
                // A settings menu, tooltip or unrelated button must never
                // authorize an AXValue lookup. Meet's neutral toggle has an
                // exact accessible name and exposes aria-pressed separately.
                let combined = !names.isEmpty && names.allSatisfy(Self.isCombinedToggle)
                let toggle = inControls && (role == kAXButtonRole || role == kAXCheckBoxRole || role == "AXSwitch")
                    && (combined || (!names.isEmpty && names.allSatisfy(Self.isCaptionToggle)))
                guard toggle || !markers.isEmpty, attribute(node, "AXHidden") as? Bool != true,
                    attribute(node, "AXEditable") as? Bool != true,
                    let bounds = frame(node), bounds.intersects(viewport) else { return }
                if !capture, !bounds.isEmpty {
                    if markers.contains(.call) || markers.contains(.preview) { roomMarkers += 1 }
                    if markers.contains(.micOn) || markers.contains(.micOff) {
                        // Use the action label only. An ambiguous or disabled toggle
                        // still counts toward duplicates, never toward a mute claim.
                        let state = markers[0]
                        let valid = (role == kAXButtonRole || role == kAXCheckBoxRole || role == "AXSwitch")
                            && names.allSatisfy { Self.signal($0) == state }
                            && markers.allSatisfy { $0 == state }
                            && attribute(node, kAXEnabledAttribute) as? Bool == true
                        microphones.append((valid ? state == .micOn : nil, inControls))
                    }
                }
                if toggle, attribute(node, kAXEnabledAttribute) as? Bool != false {
                    // AXSelected tracks selection, not whether CC is pressed.
                    // The combined button also opens a dialog. Its generic
                    // button value can describe the menu. Trust the pressed
                    // state, a dedicated checkbox/switch or the captions region.
                    if let pressed = Self.toggleState(attribute(node, "AXPressed")) {
                        markers.append(pressed)
                    } else if !combined || role != kAXButtonRole,
                        let value = Self.toggleState(attribute(node, kAXValueAttribute)) {
                        markers.append(value)
                    }
                }
                signals.formUnion(markers)
                return
            }
            guard role == kAXGroupRole || role == kAXScrollAreaRole || role == kAXToolbarRole
                || role == kAXSplitGroupRole || role == "AXRegion",
                attribute(node, "AXHidden") as? Bool != true,
                attribute(node, "AXEditable") as? Bool != true else { return }
            let subrole = attribute(node, kAXSubroleAttribute) as? String
            if let subrole, excluded.contains(subrole) { return }
            var controls = inControls || role == kAXToolbarRole
            if role == "AXRegion" || subrole == "AXLandmarkRegion" || subrole == "AXDocumentRegion" {
                let names = labels(node).map(Self.normalized).filter { !$0.isEmpty }
                if !names.isEmpty && names.allSatisfy(captionLabels.contains) {
                    guard role != kAXToolbarRole, role != kAXSplitGroupRole,
                        frame(node)?.intersects(viewport) == true else { return }
                    guard panel == nil || panel == node else { throw Failure.ambiguous }
                    panel = node
                    return
                }
                // Ignore unrelated landmarks (especially chat). Meet can wrap
                // the bottom toolbar in its own named control region.
                guard names.allSatisfy(Self.controlRegions.contains) else { return }
                if !names.isEmpty { controls = true }
            }
            for child in children(node) { try locate(child, depth: depth + 1, inControls: controls) }
        }
        for node in children(current.document) { try locate(node, depth: 0) }
        guard try selected() == current else { throw Failure.changed }
        let stage: MeetReadiness.Stage
        if signals.contains(.preview) {
            stage = signals.contains(.call) ? .unavailable : .preview
        } else if !signals.contains(.call) {
            stage = .unavailable
        } else if signals.isSuperset(of: [.on, .off]) {
            stage = .captionsUnknown
        } else if signals.contains(.off) {
            stage = .captionsOff  // Stale rows can outlive the user's click on CC.
        } else {
            stage = panel != nil || signals.contains(.on) ? .ready : .captionsUnknown
        }
        guard capture else {
            // Preview controls may sit directly on the video. During a call,
            // mute buttons outside the call toolbar can belong to participants.
            guard stage != .unavailable, roomMarkers == 1, microphones.count == 1,
                let mic = microphones.first, stage == .preview || mic.inControls
            else { return (current, stage, [], nil) }
            return (current, stage, [], mic.on)
        }
        switch stage {
        case .preview: throw Failure.preview
        case .captionsOff: throw Failure.captionsOff
        case .captionsUnknown: throw Failure.unavailable
        case .unavailable: throw Failure.call
        case .ready: break
        }

        var next = [Turn: String]()
        var result = [MeetCaption]()
        if let panel {
            guard let bounds = frame(panel), bounds.intersects(viewport),
                panelStillVisible(panel) else { throw Failure.busy }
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
                    speaker.count <= 100, let text = row.children.last?.captionText else {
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
            guard panelStillVisible(panel) else { throw Failure.busy }
            if !rows.isEmpty && result.isEmpty { throw Failure.structure }
        }
        // Chrome can switch tabs or replace the document during a slow read.
        // Discard the entire snapshot in that case, including any partial rows.
        guard try selected() == current else { throw Failure.changed }
        ids = next
        return (current, stage, result, nil)
    }

    private enum Signal { case call, preview, on, off, micOn, micOff }

    static func normalized(_ raw: String) -> String {
        let visible = raw.unicodeScalars.filter { $0.properties.generalCategory != .format }
        return String(visible).lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private static func captionLabel(_ name: String) -> String {
        name.replacingOccurrences(of: #"\s*[（(]\s*c\s*[)）]$"#, with: "", options: .regularExpression)
    }

    private static func isCaptionToggle(_ name: String) -> Bool {
        switch captionLabel(name) {
        case "captions", "closed captions", "live captions", "字幕", "实时字幕", "即時字幕":
            return true
        default: return false
        }
    }

    private static func isCombinedToggle(_ name: String) -> Bool {
        switch captionLabel(name) {
        case "captions and translation", "captions and translations", "captions & translation",
            "captions & translations", "字幕和翻译", "字幕和翻譯", "字幕與翻譯", "字幕及翻譯":
            return true
        default: return false
        }
    }

    private static func toggleState(_ value: Any?) -> Signal? {
        // Ignore strings and mixed/unknown states. NSNumber.boolValue would
        // incorrectly treat every nonzero value, including mixed, as enabled.
        guard let number = value as? NSNumber else { return nil }
        switch number.doubleValue {
        case 0: return .off
        case 1: return .on
        default: return nil
        }
    }

    private static func signal(_ name: String) -> Signal? {
        switch captionLabel(name) {
        case "turn on captions", "turn on closed captions", "show captions", "enable captions", "captions off",
            "开启字幕", "打开字幕", "启用字幕", "显示字幕", "開啟字幕", "啟用字幕", "顯示字幕":
            return .off
        case "turn off captions", "turn off closed captions", "hide captions", "disable captions", "captions on",
            "关闭字幕", "停用字幕", "隐藏字幕", "關閉字幕", "隱藏字幕":
            return .on
        default:
            switch MeetControl.identify(name) {
            case .leave: return .call
            case .join, .request, .transfer: return .preview
            case .micOn: return .micOn
            case .micOff: return .micOff
            default: return nil
            }
        }
    }

    private static var excluded: Set<String> {
        ["AXApplicationLog", "AXApplicationDialog", "AXApplicationAlertDialog",
         "AXDialog", "AXAlertDialog", "AXLandmarkComplementary", "AXApplicationStatus"]
    }

    private static var controlRegions: Set<String> {
        ["meeting controls", "call controls", "in-call controls", "meeting toolbar", "meeting",
         "会议控件", "会议控制", "會議控制項", "通话控件", "通話控件", "通话控制", "通話控制項", "会议", "會議"]
    }

    static var panelLabels: Set<String> {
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
        var captionText: String? {
            if let singleText { return singleText }
            guard !children.isEmpty, children.allSatisfy({ $0.text != nil }) else { return nil }
            return children.compactMap(\.text).joined(separator: " ")
        }
    }
}
