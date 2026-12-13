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
        case "join now", "今すぐ参加", "立即加入", "立即加入会议", "立即参加", "立即參加": return .join
        case "ask to join", "request to join", "参加をリクエスト", "请求加入", "申请加入", "要求加入",
            "请求加入会议", "申请加入会议": return .request
        case "switch here", "switch to this device", "在此处切换", "切换到此设备", "切換至這裡", "ここに切り替える":
            return .transfer
        case "leave call", "leave meeting", "end call", "通話から退出", "通話を終了", "退出通话", "离开通话", "離開通話":
            return .leave
        default: return nil
        }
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

    var summary: String {
        let mic = one(\.isMic).map { $0.kind == .micOn ? "on" : "off" } ?? "unavailable"
        let camera = one(\.isCamera).map { $0.kind == .cameraOn ? "on" : "off" } ?? "unavailable"
        let location: String
        switch stage {
        case .call: location = "In call"
        case .transfer: location = "Preview · Joined elsewhere"
        case .preview: location = "Preview"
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
            return .blocked("Join is not available yet. Check the Meet tab.")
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
        guard document == next.document, url == next.url, stage == next.stage,
            plan(action) == next.plan(action)
        else { return false }
        // Do not enter with different mic/camera settings from the start of the hold.
        if action == .meetJoin {
            let media: (Button) -> Bool = { $0.kind.isMic || $0.kind.isCamera }
            return buttons.filter(media) == next.buttons.filter(media)
        }
        return true
    }
}
