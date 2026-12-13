import Foundation

// No guess based on tab titles or on a single "Join" button. The top-level web
// area must belong to Meet, have a room code and expose a pre-join control.
enum MeetControl: Equatable {
    case micOff, micOn, cameraOff, cameraOn, check, audio, join, request, inCall

    static func identify(_ raw: String) -> Self? {
        let name = raw.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(
                of: #"\s*[（(]\s*(?:⌘|command|cmd|ctrl)\s*\+?\s*[de]\s*[)）]$"#,
                with: "", options: .regularExpression)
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
        case "join now", "今すぐ参加", "立即加入", "立即参加", "立即參加": return .join
        case "ask to join", "request to join", "参加をリクエスト", "请求加入", "申请加入", "要求加入": return .request
        case "leave call", "leave meeting", "end call", "通話から退出", "通話を終了", "退出通话", "離開通話":
            return .inCall
        default: return nil
        }
    }

    var isMic: Bool { self == .micOn || self == .micOff }
    var isCamera: Bool { self == .cameraOn || self == .cameraOff }
    var isJoin: Bool { self == .join || self == .request }
}

struct MeetPreview<Node: Hashable> {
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
    let room: String
    let buttons: [Button]

    static func isRoom(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "https" && url.host?.lowercased() == "meet.google.com"
            && url.user == nil && url.password == nil && (url.port == nil || url.port == 443)
            && url.path.range(of: #"^/[a-z]{3}-[a-z]{4}-[a-z]{3}/?$"#, options: .regularExpression) != nil
    }

    init?(document: Node, url: URL, buttons: [Button]) {
        guard Self.isRoom(url),
            !buttons.contains(where: { $0.kind == .inCall }),
            buttons.filter({ $0.kind.isJoin }).count == 1,
            buttons.contains(where: { $0.kind.isMic || $0.kind.isCamera })
        else { return nil }
        self.document = document
        room = url.path
        self.buttons = buttons
    }

    func plan(_ action: PadAction) -> Plan {
        func one(_ match: (MeetControl) -> Bool) -> Button? {
            let items = buttons.filter { match($0.kind) }
            return items.count == 1 && items[0].enabled ? items[0] : nil
        }
        switch action {
        case .meetMic:
            if let mic = one(\.isMic) { return .press(mic) }
        case .meetCamera:
            if let camera = one(\.isCamera) { return .press(camera) }
        case .meetJoin:
            if let join = one(\.isJoin) { return .press(join) }
        case .meetCheck:
            if let test = one({ $0 == .check }) { return .press(test) }
            if let input = one({ $0 == .audio }) { return .press(input) }
            // Some versions of Meet display the moving bars in the preview
            // itself. Focus the live microphone without changing its mute state.
            if let mic = one(\.isMic) {
                return mic.kind == .micOn
                    ? .showMeter(mic) : .blocked("Turn on the Meet mic to check its level.")
            }
        default: break
        }
        return .blocked("This control is unavailable in the Meet preview.")
    }

    func stillTargets(_ next: Self, action: PadAction) -> Bool {
        guard document == next.document, room == next.room, plan(action) == next.plan(action)
        else { return false }
        // Do not enter with different mic/camera settings from the start of the hold.
        if action == .meetJoin {
            let media: (Button) -> Bool = { $0.kind.isMic || $0.kind.isCamera }
            return buttons.filter(media) == next.buttons.filter(media)
        }
        return true
    }
}
