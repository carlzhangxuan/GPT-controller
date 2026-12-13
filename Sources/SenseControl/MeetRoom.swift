import Foundation

// Labels describe the action offered by Meet, so “Turn on” means the device is off.
enum MeetControl: Equatable {
    case micOff, micOn, cameraOff, cameraOn, check, audio, videoInput, join, request, transfer, leave

    static func identify(_ raw: String) -> Self? {
        let name = raw.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(
                of: #"\s*[（(]\s*(?:⌘|command|cmd|ctrl)\s*\+?\s*[de]\s*[)）]$"#,
                with: "", options: .regularExpression)
        // Meet appends the selected device to the accessible name. Never keep
        // the device name or treat this selector as a mute or camera toggle.
        if let separator = name.firstIndex(where: { $0 == ":" || $0 == "：" }),
            !name[name.index(after: separator)...].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        {
            switch name[..<separator].trimmingCharacters(in: .whitespacesAndNewlines) {
            case "microphone", "麦克风", "麥克風", "マイク": return .audio
            case "camera", "摄像头", "攝影機", "カメラ": return .videoInput
            default: break
            }
        }
        switch name {
        case "turn on microphone", "unmute microphone", "unmute", "turn on mic",
            "マイクをオンにする", "マイクをオン", "打开麦克风", "开启麦克风", "開啟麥克風":
            return .micOff
        case "turn off microphone", "mute microphone", "mute", "turn off mic",
            "マイクをオフにする", "マイクをオフ", "关闭麦克风", "關閉麥克風":
            return .micOn
        case "turn on camera", "turn on video", "カメラをオンにする", "カメラをオン",
            "开启摄像头", "打开摄像头", "開啟攝影機":
            return .cameraOff
        case "turn off camera", "turn off video", "カメラをオフにする", "カメラをオフ",
            "关闭摄像头", "關閉攝影機":
            return .cameraOn
        case "check microphone", "test microphone", "test mic", "check your audio and video",
            "check audio and video", "マイクをテスト", "测试麦克风", "測試麥克風":
            return .check
        case "microphone", "microphone settings", "audio settings", "more audio options",
            "select a microphone", "select microphone", "マイク", "音声設定", "音频设置", "麦克风", "麥克風":
            return .audio
        case "switch here", "switch to this device", "在此处切换", "切换到此设备", "切換至這裡", "ここに切り替える":
            return .transfer
        default: break
        }
        // A call-ending button is a stage marker only. Match its optional
        // shortcut independently so it cannot turn any label into Join.
        let leave = name.replacingOccurrences(
            of: #"\s*[（(]\s*(?:(?:⌘|⇧|⌥|ctrl|cmd|control|command|option|alt|shift)\s*\+?\s*)+q\s*[)）]$"#,
            with: "", options: .regularExpression)
        switch leave {
        case "leave call", "leave meeting", "end call", "leave this call", "leave the call",
            "通話から退出", "通話を終了", "退出通话", "退出通話", "离开通话", "離開通話",
            "离开会议", "離開會議", "退出会议", "退出會議", "结束通话", "結束通話": return .leave
        default: return joinLabel(raw)
        }
    }

    // A button name can span multiple runs of visible text. Match the whole
    // label, never just a "Join now" prefix on a phone or companion action.
    private static func joinLabel(_ raw: String) -> Self? {
        let text = raw.lowercased().unicodeScalars.filter {
            $0.properties.generalCategory != .format
        }
        let name = String(text).split(whereSeparator: \.isWhitespace).joined(separator: " ")
            .replacingOccurrences(
                of: #"\s*(?:[（(]\s*(?:(?:⌘|cmd|command|ctrl)\s*\+?\s*)?(?:enter|return|回车|回車|⏎|↵|↩)\s*[)）]|[⏎↵↩])$"#,
                with: "", options: .regularExpression)
        switch name {
        case "join now", "join meeting", "join the meeting", "今すぐ参加": return .join
        case "ask to join", "request to join", "参加をリクエスト": return .request
        default: break
        }
        switch name.filter({ !$0.isWhitespace }) {
        case "立即加入", "立即加入会议", "立即加入會議", "加入会议", "加入會議", "立即参加", "立即參加": return .join
        case "请求加入", "請求加入", "申请加入", "申請加入", "要求加入", "请求加入会议", "申请加入会议",
            "請求加入會議", "申請加入會議", "要求加入會議": return .request
        default: return nil
        }
    }

    // Chrome can expose an untitled button's text as its value or as static
    // text children. Only use these fallbacks for otherwise unnamed buttons.
    static func buttonKind(names: [String], help: String?, fallback: () -> [String]) -> Self? {
        let nonempty: (String) -> Bool = { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        let titles = names.filter(nonempty)
        let labels = titles.isEmpty ? fallback().filter(nonempty) : titles
        var kinds = titles.isEmpty ? labels.compactMap(joinLabel) : labels.compactMap(identify)
        let allNamed = !labels.isEmpty && labels.count == kinds.count
        if let hint = help.flatMap(identify) { kinds.append(hint) }
        guard let first = kinds.first, kinds.allSatisfy({ $0 == first }) else { return nil }
        if first.isJoin && !allNamed { return nil }
        return first
    }

    var isMic: Bool { self == .micOn || self == .micOff }
    var isCamera: Bool { self == .cameraOn || self == .cameraOff }
    var isJoin: Bool { self == .join || self == .request }
    var isMarker: Bool { isJoin || self == .leave || self == .transfer }
}

struct MeetRoom<Node: Hashable> {
    enum Stage { case preview, transfer, call }
    struct Button: Equatable {
        let node: Node
        let kind: MeetControl
        var enabled = true
        var joinFrame: CGRect?
    }
    enum Plan: Equatable {
        case press(Button)
        case showMeter(Button)
        case blocked(String)
    }

    let document: Node
    let url: URL
    let stage: Stage
    let buttons: [Button]

    static func isRoom(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "https" && url.host?.lowercased() == "meet.google.com"
            && url.user == nil && url.password == nil && (url.port == nil || url.port == 443)
            && url.path.range(of: #"^/[a-z]{3}-[a-z]{4}-[a-z]{3}/?$"#, options: .regularExpression) != nil
    }

    init?(document: Node, url: URL, buttons: [Button]) {
        // The leave button identifies the call. It is never an action target.
        let markers = buttons.filter { $0.kind.isMarker }
        guard Self.isRoom(url), markers.count <= 1,
            buttons.contains(where: { $0.kind.isMic || $0.kind.isCamera })
        else { return nil }
        switch markers.first?.kind {
        case .leave: stage = .call
        case .transfer: stage = .transfer
        case .join, .request: stage = .preview
        case nil:
            // During loading, the device pickers may appear before the join CTA.
            guard buttons.contains(where: { $0.kind == .audio }),
                buttons.contains(where: { $0.kind == .videoInput }),
                buttons.contains(where: { $0.kind.isMic }), buttons.contains(where: { $0.kind.isCamera })
            else { return nil }
            stage = .preview
        default: return nil
        }
        self.document = document
        self.url = url
        self.buttons = buttons
    }

    private func one(_ match: (MeetControl) -> Bool) -> Button? {
        let items = buttons.filter { match($0.kind) }
        return items.count == 1 && items[0].enabled ? items[0] : nil
    }

    // Device pickers and toggles can be exposed before Chrome publishes
    // Join. A disabled Join or a transfer is a decision, not a missing label.
    var missingJoin: Bool { stage == .preview && !buttons.contains { $0.kind.isMarker } }

    func canRefreshMissingJoin(from next: Self) -> Bool {
        missingJoin && next.stage == .preview && document == next.document && url == next.url
            && sameMedia(as: next, matching: \.isMic) && sameMedia(as: next, matching: \.isCamera)
    }

    var summary: String {
        let mic = one(\.isMic).map { $0.kind == .micOn ? "on" : "off" } ?? "unavailable"
        let camera = one(\.isCamera).map { $0.kind == .cameraOn ? "on" : "off" } ?? "unavailable"
        let location: String
        switch stage {
        case .call: location = "In call"
        case .transfer: location = "Preview · Joined elsewhere"
        case .preview:
            switch one(\.isJoin)?.kind {
            case .join: location = "Preview · Join ready"
            case .request: location = "Preview · Ask to join"
            default: location = "Preview · Join unavailable"
            }
        }
        return "\(location) · Mic \(mic) · Camera \(camera)"
    }

    func plan(_ action: PadAction) -> Plan {
        switch action {
        case .meetMic, .meetHoldMic:
            if let mic = one(\.isMic) { return .press(mic) }
        case .meetCamera, .meetHoldCamera:
            if let camera = one(\.isCamera) { return .press(camera) }
        case .meetJoin:
            if stage == .transfer { return .blocked("Already joined elsewhere. Switch devices in Meet.") }
            guard stage == .preview else { return .blocked("Already in the call. Join is inactive.") }
            if let join = one(\.isJoin) { return .press(join) }
            if buttons.contains(where: { $0.kind.isJoin }) {
                return .blocked("Meet disabled the Join button. Wait for it to be ready.")
            }
            return .blocked("Join button not found. Check the Meet preview.")
        case .meetCheck:
            if stage != .call, let test = one({ $0 == .check }) { return .press(test) }
            if let input = one({ $0 == .audio }) { return .press(input) }
            guard stage != .call else { return .blocked("Meet audio settings are unavailable.") }
            // Some versions of Meet display the moving bars in the preview
            // itself. Focus the live microphone without changing its mute state.
            if let mic = one(\.isMic) {
                return mic.kind == .micOn
                    ? .showMeter(mic) : .blocked("Turn on the Meet mic to check its level.")
            }
        default: break
        }
        return .blocked("This control is unavailable in Google Meet.")
    }

    func stillTargets(_ next: Self, action: PadAction) -> Bool {
        if case .blocked = plan(action) { return false }
        guard document == next.document, url == next.url, stage == next.stage
        else { return false }
        guard action == .meetJoin else { return plan(action) == next.plan(action) }

        // Meet can recreate controls during the hold. A replacement must be
        // the same unique enabled Join action in the same place. Its frame is
        // only used to compare elements, never to position the pointer.
        guard let original = one(\.isJoin), let current = next.one(\.isJoin),
            original.kind == current.kind else { return false }
        if original.node != current.node {
            guard let frame = original.joinFrame, !frame.isEmpty, frame == current.joinFrame else { return false }
        }
        return sameMedia(as: next, matching: \.isMic) && sameMedia(as: next, matching: \.isCamera)
    }

    func joinFeedback(_ after: Self?) -> String {
        let unknown = "Join unconfirmed. Check Google Meet."
        guard stage == .preview, let before = one(\.isJoin),
            let after, document == after.document, url == after.url else { return unknown }
        if after.stage == .call { return "Joined Google Meet." }
        if after.stage == .preview && after.one(\.isJoin)?.kind == before.kind {
            return "Still in preview. Check the Join button in Meet."
        }
        return unknown
    }

    private func sameMedia(as next: Self, matching device: (MeetControl) -> Bool) -> Bool {
        let before = buttons.filter { device($0.kind) }
        let after = next.buttons.filter { device($0.kind) }
        return before.count <= 1 && before.count == after.count
            && before.first?.kind == after.first?.kind && before.first?.enabled == after.first?.enabled
    }
}
