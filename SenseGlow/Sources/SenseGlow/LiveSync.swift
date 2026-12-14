import AVFoundation
import Combine
import GlowCore

enum LightMode: String, CaseIterable {
    case effects = "Effects"
    case screen = "Screen"
    case mic = "Mic"
    case output = "Output"
    var isAudio: Bool { self == .mic || self == .output }
    var icon: String {
        switch self {
        case .effects: return "sparkles"
        case .screen: return "display"
        case .mic: return "mic"
        case .output: return "speaker.wave.2"
        }
    }
}

/// Source selection and UI state are main-thread only. A single serial control
/// queue sequences audio start/stop, including rapid source changes.
final class LiveSync: ObservableObject {
    @Published private(set) var mode = LightMode.effects
    @Published private(set) var active = false
    @Published private(set) var started = false
    @Published private(set) var received = false
    private(set) var level = 0.0
    @Published private(set) var message: String?
    @Published private(set) var screenName: String?
    @Published private(set) var inputs = [InputChoice]()
    @Published private(set) var route: PlaybackRoute?
    @Published var inputID = ""
    @Published var mirrored = UserDefaults.standard.bool(forKey: "screenMirror") {
        didSet { UserDefaults.standard.set(mirrored, forKey: "screenMirror") }
    }
    @Published var micGain = gain("micGain") {
        didSet { UserDefaults.standard.set(micGain, forKey: "micGain") }
    }
    @Published var outputGain = gain("outputGain") {
        didSet { UserDefaults.standard.set(outputGain, forKey: "outputGain") }
    }
    private static func gain(_ key: String) -> Double {
        let value = UserDefaults.standard.double(forKey: key)
        return (0.25...3).contains(value) ? value : 1
    }
    private var feed: SyncBuffer?
    private var screen: ScreenSource?
    private let controls = DispatchQueue(label: "SenseGlow.CaptureControl", qos: .userInitiated)
    private var stopAudio: (() -> Void)?
    private var quietSince: Double?
    @Published private(set) var quiet = false
    var didChange: () -> Void = {}

    func select(_ newMode: LightMode) {
        guard newMode != mode else { return }
        stop()
        mode = newMode
        refreshDevices()
    }

    func refreshDevices() {
        switch mode {
        case .mic:
            let devices = InputChoice.available()
            if inputs != devices { inputs = devices }
            if !devices.contains(where: { $0.id == inputID }) {
                if active { stop("Microphone disconnected. Choose another input.") }
                let id = devices.first?.id ?? ""
                if id != inputID { inputID = id }
            }
        case .output:
            let next = PlaybackRoute.current()
            guard next != route else { return }
            let previous = route
            route = next
            if active, previous?.id != next?.id {
                stop()
                if next != nil { start() }
                else { message = "No playback device. Connect one and restart sync." }
            }
        default: break
        }
    }

    func start() {
        guard !active, mode != .effects else { return }
        refreshDevices()
        guard mode != .mic || !inputID.isEmpty else { message = "No microphone found."; return }
        guard mode != .output || route != nil else { message = "No playback device found."; return }
        message = nil
        let signal = SyncBuffer(mode == .screen ? .screen : mode == .mic ? .mic : .output)
        feed = signal
        active = true
        didChange()
        let fail: (String) -> Void = { [weak self, weak signal] text in
            DispatchQueue.main.async { [weak self, weak signal] in
                guard let signal, self?.feed === signal else { return }
                self?.stop(text)
            }
        }
        switch mode {
        case .screen:
            let source = ScreenSource(colors: { [weak signal] in signal?.accept(frame: $0) },
                                      selected: { [weak self, weak signal] name in
                guard let signal, self?.feed === signal else { return }
                self?.screenName = name
                self?.started = true
            }, failure: fail)
            screen = source
            source.choose()
        case .mic:
            let id = inputID
            let authorize: (Bool) -> Void = { [weak self, weak signal] granted in
                DispatchQueue.main.async { [weak self, weak signal] in
                    guard let self, let signal, self.feed === signal else { return }
                    if granted { self.beginAudio(signal: signal, id: id, fail: fail) }
                    else { self.stop("Allow Sense Glow in System Settings → Privacy & Security → Microphone.") }
                }
            }
            switch AVCaptureDevice.authorizationStatus(for: .audio) {
            case .notDetermined: AVCaptureDevice.requestAccess(for: .audio, completionHandler: authorize)
            case .authorized: authorize(true)
            default: authorize(false)
            }
        case .output:
            beginAudio(signal: signal, id: nil, fail: fail)
        case .effects: break
        }
    }

    private func beginAudio(signal: SyncBuffer, id: String?, fail: @escaping (String) -> Void) {
        let receive: ([Float], Double) -> Void = { [weak signal] in signal?.accept(samples: $0, rate: $1) }
        let begin: () throws -> Void
        let end: () -> Void
        if let id {
            let source = MicSource(samples: receive, failure: fail)
            begin = { try source.start(id: id) }
            end = { source.stop() }
        } else {
            let source = OutputTap()
            begin = { try source.start(samples: receive, failure: fail) }
            end = { source.stop() }
        }
        stopAudio = { [controls] in controls.async { end() } }
        controls.async { [weak self] in
            guard signal.open else { return }
            do {
                try begin()
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.feed === signal else { return }
                    self.started = true
                }
            } catch {
                end()
                fail(error.localizedDescription)
            }
        }
    }

    func stop(_ reason: String? = nil, notify: Bool = true) {
        message = reason
        guard active else { return }
        feed?.clear()
        feed = nil
        screen?.stop()
        screen = nil
        stopAudio?()
        stopAudio = nil
        active = false
        started = false
        received = false
        screenName = nil
        level = 0
        quietSince = nil
        quiet = false
        if notify { didChange() }
    }

    func finishCleanup() {
        let finished = DispatchSemaphore(value: 0)
        controls.async { finished.signal() }
        _ = finished.wait(timeout: .now() + .milliseconds(450))
    }

    func nextFrame(settings: GlowSettings, now: Double) -> StripFrame? {
        guard let feed else { return nil }
        let result = feed.snapshot(brightness: settings.brightness, hue: settings.hue,
                                   sensitivity: mode == .mic ? micGain : outputGain, mirror: mirrored)
        if received != result.received { received = result.received }
        if mode.isAudio, started {
            if level != result.level { level = result.level }
            if level < 0.008 { quietSince = quietSince ?? now }
            else { quietSince = nil }
            let noSignal = now - (quietSince ?? now) > 3
            if quiet != noSignal { quiet = noSignal }
        }
        return result.frame
    }
}
