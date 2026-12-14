import ControllerCore
import Foundation

enum PadAction: String, Codable, CaseIterable, Identifiable {
    // Runtime marker for per-input local actions. Never a portable profile action.
    case generalAction
    case none, talk, send, steer, cancel, lineBreak, delete, undo, redo, pointer, click, open
    case up, down, left, right, selectAll, copy, paste, home, end, newChat
    case meetMic, meetHoldMic, meetCamera, meetHoldCamera, meetCheck, meetJoin
    case modelLayer, modelPicker, effortPicker
    case musicPlayPause, musicPrevious, musicNext, musicVolumeUp, musicVolumeDown
    case musicSeekBack, musicSeekForward, musicStop, musicQueue, musicNowPlaying
    case musicMiniPlayer, musicVisualizer, musicSearch, musicOpen
    var isPicker: Bool { self == .modelPicker || self == .effortPicker }
    var isArrow: Bool { [.up, .down, .left, .right].contains(self) }
    var isMusic: Bool {
        switch self {
        case .musicPlayPause, .musicPrevious, .musicNext, .musicVolumeUp, .musicVolumeDown,
             .musicSeekBack, .musicSeekForward, .musicStop, .musicQueue, .musicNowPlaying,
             .musicMiniPlayer, .musicVisualizer, .musicSearch, .musicOpen: return true
        default: return false
        }
    }
    var isMeet: Bool {
        switch self {
        case .meetMic, .meetHoldMic, .meetCamera, .meetHoldCamera, .meetCheck, .meetJoin: return true
        default: return false
        }
    }
    var id: String { rawValue }
    var name: String {
        switch self {
        case .generalAction: return "Custom action"
        case .none: return "Unassigned"
        case .talk: return "Hold to dictate"
        case .send: return "Send"
        case .steer: return "Steer queued"
        case .cancel: return "Cancel"
        case .lineBreak: return "New line"
        case .delete: return "Backspace"
        case .undo: return "Undo"
        case .redo: return "Redo"
        case .pointer: return "Hold for pointer"
        case .click: return "Left click"
        case .open: return "Hold to open GPT"
        case .up: return "Cursor up"
        case .down: return "Cursor down"
        case .left: return "Cursor left"
        case .right: return "Cursor right"
        case .selectAll: return "Select all"
        case .copy: return "Copy"
        case .paste: return "Paste"
        case .home: return "Start of line"
        case .end: return "End of line"
        case .newChat: return "New chat"
        case .modelLayer: return "Model controls"
        case .modelPicker: return "Open models"
        case .effortPicker: return "Open effort"
        case .meetMic: return "Toggle mic"
        case .meetHoldMic: return "Hold to talk"
        case .meetCamera: return "Toggle camera"
        case .meetHoldCamera: return "Hold for camera"
        case .meetCheck: return "Check mic"
        case .meetJoin: return "Join meeting"
        case .musicPlayPause: return "Play / Pause"
        case .musicPrevious: return "Previous track"
        case .musicNext: return "Next track"
        case .musicVolumeUp: return "Volume up"
        case .musicVolumeDown: return "Volume down"
        case .musicSeekBack: return "Seek backward"
        case .musicSeekForward: return "Seek forward"
        case .musicStop: return "Stop playback"
        case .musicQueue: return "Show queue"
        case .musicNowPlaying: return "Show current song"
        case .musicMiniPlayer: return "Toggle MiniPlayer"
        case .musicVisualizer: return "Toggle visualizer"
        case .musicSearch: return "Search Music"
        case .musicOpen: return "Open Music"
        }
    }
}

enum SendKey: String, Codable, CaseIterable {
    case enter = "Return"
    case command = "⌘ Return"
    case control = "⌃ Return"
}
struct Preferences: Equatable, Codable {
    // Missing selection means a pre-1.6 installation. Its original ChatGPT
    // fields keep their existing coding keys and stay scoped to ChatGPT.
    private var selectedApplication: ApplicationProfile?
    var application: ApplicationProfile {
        get { selectedApplication ?? .chatGPT }
        set { selectedApplication = newValue }
    }
    var importedMeet: MeetMapping?
    var meetBindings: [String: PadAction]?
    var importedVoice: VoiceInputMapping?
    var generalHotkeys: [String: UInt64]?
    var generalBindings: [String: GeneralAction]?
    var voiceBindings: [String: PadAction]?
    var importedMusic: MusicMapping?
    var musicBindings: [String: PadAction]?
    private var selectedVoiceLanguage: VoiceLanguage?
    var voiceLanguage: VoiceLanguage {
        get { selectedVoiceLanguage ?? .chinese }
        set { selectedVoiceLanguage = newValue }
    }
    var importedProfile: MappingProfile?
    var profile: MappingProfile { importedProfile?.withPickerDefaults() ?? .builtIn }
    var apps: [String] { [profile.primaryBundle, profile.classicBundle] }
    func appName(_ id: String) -> String {
        id == profile.classicBundle ? "ChatGPT Classic" : "ChatGPT"
    }
    // Missing in preferences written before 1.18. None remains distinct from a missing field.
    private var savedGlobalShortcuts: GlobalShortcuts?
    var globalShortcuts: GlobalShortcuts {
        get { savedGlobalShortcuts ?? GlobalShortcuts() }
        set { savedGlobalShortcuts = newValue == GlobalShortcuts() ? nil : newValue }
    }
    var enabled = true
    // Optional for compatibility with mappings saved before native dictation.
    var summonForDictation: Bool?
    var shortcutOverrides: [String: Shortcut]?
    var canSummon: Bool { summonForDictation ?? true }
    var steerActivationOverride: SteerActivation?
    var steerActivation: SteerActivation {
        get { steerActivationOverride ?? profile.steering.activation ?? .click }
        set { steerActivationOverride = newValue }
    }
    var holdSendOverride: Int?
    var holdSendMilliseconds: Int {
        get { holdSendOverride ?? profile.steering.holdSendMilliseconds }
        set { holdSendOverride = newValue }
    }
    var sendKey = SendKey.enter
    var openApp = MappingProfile.builtIn.primaryBundle
    var allowBoth = true
    var checkFocus = true
    var pointerSpeed = 920.0
    var deadZone = 0.19
    var invertScroll = false
    var bindings: [String: PadAction] = [:]
    // Keep the original 1.14 key for ChatGPT, including when upgrading
    // while a different profile is active.
    var desktopBindings: [String: PadAction]?
    var meetDesktopBindings: [String: PadAction]?
    var generalDesktopBindings: [String: PadAction]?
    var musicDesktopBindings: [String: PadAction]?
    subscript(_ key: PadKey) -> PadAction {
        get {
            let action: PadAction
            switch application {
            case .chatGPT: action = bindings[key.rawValue] ?? profile.buttons[key.rawValue] ?? .none
            case .googleMeet:
                action = meetBindings?[key.rawValue] ?? meetProfile.buttons[key.rawValue] ?? .none
            case .voiceInput:
                if generalAction(for: .pad(key)) != nil { return .generalAction }
                action = voiceBindings?[key.rawValue] ?? voiceProfile.buttons[key.rawValue] ?? .none
            case .appleMusic:
                action = musicBindings?[key.rawValue] ?? musicProfile.buttons[key.rawValue] ?? .none
            }
            return application.accepts(action) ? action : .none
        }
        set {
            guard application.accepts(newValue) else { return }
            switch application {
            case .chatGPT: bindings[key.rawValue] = newValue
            case .googleMeet:
                if meetBindings == nil { meetBindings = [:] }
                meetBindings?[key.rawValue] = newValue
            case .voiceInput:
                clearGeneral(.pad(key))
                if voiceBindings == nil { voiceBindings = [:] }
                voiceBindings?[key.rawValue] = newValue
            case .appleMusic:
                if musicBindings == nil { musicBindings = [:] }
                musicBindings?[key.rawValue] = newValue
            }
        }
    }
    // Store and export the original profile even while its key is reserved.
    func activeAction(for key: PadKey) -> PadAction {
        globalShortcuts.reserves(key) ? .none : self[key]
    }
    func key(_ action: PadAction) -> String? {
        PadKey.allCases.first { !globalShortcuts.reserves($0) && self[$0] == action }?.name
    }
    func permits(_ bundle: String?) -> Bool {
        guard application == .chatGPT, enabled, let bundle, apps.contains(bundle) else { return false }
        return allowBoth || openApp == bundle
    }
    static let storeKey = "SenseControl.Preferences.v1"
    static func load(from defaults: UserDefaults = .standard) -> Preferences {
        if let data = defaults.data(forKey: storeKey),
            let saved = try? JSONDecoder().decode(Self.self, from: data) {
            return saved
        }
        var fresh = Preferences()
        fresh.application = .voiceInput
        return fresh
    }
    func save() {
        if let data = try? JSONEncoder().encode(self) {
            UserDefaults.standard.set(data, forKey: Self.storeKey)
        }
    }
}

enum VoicePhase: String {
    case idle = "Ready"
    case opening = "Opening ChatGPT"
    case listening = "Dictating in ChatGPT"
    case finishing = "Finishing dictation"
}

// One trigger owns one session. A delayed activation may start recording only while that trigger is still held.
struct VoiceGate {
    private(set) var phase = VoicePhase.idle
    private(set) var owner: ChatInput?
    private(set) var generation = 0
    private var nextSend = 0.0
    private var settlingUntil = 0.0
    func remainingSettleTime(now: Double) -> Double { max(0, settlingUntil - now) }
    mutating func start(_ key: PadKey) -> Int? { start(source: .pad(key)) }
    mutating func start(source: ChatInput) -> Int? {
        guard phase == .idle else { return nil }
        generation += 1
        phase = .opening
        owner = source
        return generation
    }
    mutating func didBegin(_ token: Int) -> Bool {
        guard active(token), phase == .opening else { return false }
        phase = .listening
        return true
    }
    mutating func release(_ key: PadKey) -> Bool { release(source: .pad(key)) }
    mutating func release(source: ChatInput) -> Bool {
        guard owner == source else { return false }
        if phase == .opening {
            reset()
            return false
        }
        guard phase == .listening else { return false }
        phase = .finishing
        return true
    }
    func active(_ token: Int) -> Bool { generation == token && phase != .idle }
    mutating func reset() {
        phase = .idle
        owner = nil
    }
    mutating func lockAfterDictation(now: Double) {
        settlingUntil = now + 0.4
        nextSend = max(nextSend, settlingUntil)
    }
    mutating func allowSend(now: Double) -> Bool {
        guard phase == .idle, now >= nextSend else { return false }
        nextSend = now + 0.65
        return true
    }
}
