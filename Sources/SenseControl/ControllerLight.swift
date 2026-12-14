import Combine
import ControllerCore
import Foundation

enum LightMode: String, CaseIterable, Identifiable {
    case status = "Status"
    case rainbow = "Rainbow"
    case system = "System"
    var id: String { rawValue }
}

enum LightSignal: String, CaseIterable {
    case idle = "Idle"
    case listening = "Listening"
    case finishing = "Processing"
    case live = "Meet mic on"
    case muted = "Meet muted"

    static func resolve(profile: ApplicationProfile, phase: VoicePhase, microphoneOn: Bool?) -> Self {
        if profile == .googleMeet {
            guard let microphoneOn else { return .idle }
            return microphoneOn ? .live : .muted
        }
        switch phase {
        case .idle: return .idle
        case .opening, .finishing: return .finishing
        case .listening: return .listening
        }
    }

    var rgb: SIMD3<Float> {
        switch self {
        case .idle: return SIMD3(0, 0.24, 1)
        case .listening, .live: return SIMD3(1, 0.012, 0.026)
        case .finishing: return SIMD3(0.58, 0.06, 1)
        case .muted: return SIMD3(1, 0.27, 0)
        }
    }
}

/// Changes to light preferences must not reset a held trigger or a live microphone.
/// Only the preview and the light control observe animated frames.
final class ControllerLight: ObservableObject {
    private static let modeKey = "SenseControl.LightBar.mode"
    private static let levelKey = "SenseControl.LightBar.brightness"
    private let defaults: UserDefaults?
    private let clock: () -> TimeInterval
    private var output: LightBarOutput?
    private var profile: ApplicationProfile?
    private var timer: Timer?
    private var demoStart: TimeInterval?
    private var cycleStart: TimeInterval = 0
    private let automatic: Bool

    @Published var mode: LightMode {
        didSet {
            guard oldValue != mode else { return }
            defaults?.set(mode.rawValue, forKey: Self.modeKey)
            demoStart = nil
            cycleStart = clock()
            render()
            modeChanged()
        }
    }
    @Published var brightness: Double {
        didSet {
            guard brightness != oldValue else { return }
            defaults?.set(Self.level(brightness), forKey: Self.levelKey)
            render()
        }
    }
    enum Availability: String {
        case disconnected = "No controller"
        case unsupported = "Light unavailable"
        case paused = "Paused"
        case ready = "Ready"
    }
    @Published private(set) var availability = Availability.disconnected
    @Published private(set) var signal = LightSignal.idle
    @Published private(set) var color: SIMD3<Float>?
    private(set) var originalColor: SIMD3<Float>?
    @Published private(set) var testing = false
    var modeChanged: () -> Void = {}
    var canTest: Bool { availability == .ready && signal == .idle }
    var status: String {
        guard availability == .ready else { return availability.rawValue }
        if testing { return "Light test" }
        if mode == .system { return "System color" }
        if signal == .idle && mode == .rainbow { return mode.rawValue }
        return signal.rawValue
    }

    init(defaults: UserDefaults? = .standard, automatic: Bool = true,
         clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.defaults = defaults
        self.clock = clock
        self.automatic = automatic
        mode = defaults?.string(forKey: Self.modeKey).flatMap(LightMode.init(rawValue:)) ?? .status
        brightness = Self.level(defaults?.object(forKey: Self.levelKey) as? Double ?? 0.8)
        cycleStart = clock()
    }

    private static func level(_ value: Double) -> Double {
        value.isFinite ? min(1, max(0.1, value)) : 0.8
    }

    func update(output next: LightBarOutput?, connected: Bool, enabled: Bool,
                profile: ApplicationProfile, signal nextSignal: LightSignal) {
        let nextState: Availability = !connected ? .disconnected :
            (!enabled ? .paused : (next == nil ? .unsupported : .ready))
        if output !== next || profile != self.profile || availability != nextState {
            output?.apply(nil)
            output = next
            self.profile = profile
            availability = nextState
            demoStart = nil
            cycleStart = clock()
        }
        if signal != nextSignal {
            signal = nextSignal
            demoStart = nil
        }
        render()
    }

    func toggleTest() {
        guard canTest else { return }
        demoStart = demoStart == nil ? clock() : nil
        render()
    }

    // One RGB zone. Interpolate across six hue sectors at constant peak output.
    static func rainbow(_ turns: Double) -> SIMD3<Float> {
        let position = (turns - floor(turns)) * 6
        let fraction = Float(position - floor(position))
        switch Int(position) {
        case 0: return SIMD3(1, fraction, 0)
        case 1: return SIMD3(1 - fraction, 1, 0)
        case 2: return SIMD3(0, 1, fraction)
        case 3: return SIMD3(0, 1 - fraction, 1)
        case 4: return SIMD3(fraction, 0, 1)
        default: return SIMD3(1, 0, 1 - fraction)
        }
    }

    func render() {
        let now = clock()
        if let demoStart, now - demoStart >= 8 { self.demoStart = nil }
        if testing != (demoStart != nil) { testing = demoStart != nil }
        let animate = availability == .ready && signal == .idle && (testing || mode == .rainbow)
        if animate && automatic && timer == nil {
            let tick = Timer(timeInterval: 1.0 / 15, repeats: true) { [weak self] _ in self?.render() }
            tick.tolerance = 0.01
            RunLoop.main.add(tick, forMode: .common)
            timer = tick
        } else if !animate {
            timer?.invalidate()
            timer = nil
        }
        var next: SIMD3<Float>?
        if availability == .ready && (mode != .system || testing) {
            let rgb: SIMD3<Float>
            if let demoStart {
                let elapsed = now - demoStart
                switch elapsed {
                case ..<4: rgb = Self.rainbow(elapsed / 4 + 2.0 / 3)
                case ..<5: rgb = LightSignal.listening.rgb
                case ..<6: rgb = LightSignal.finishing.rgb
                case ..<7: rgb = LightSignal.muted.rgb
                default: rgb = LightSignal.idle.rgb
                }
            } else {
                rgb = animate ? Self.rainbow((now - cycleStart) / 12 + 2.0 / 3) : signal.rgb
            }
            next = rgb * Float(Self.level(brightness))
        }
        output?.apply(next)
        originalColor = next == nil ? output?.currentColor : nil
        if next != color { color = next }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        output?.apply(nil)
        output = nil
        originalColor = nil
        demoStart = nil
        testing = false
        color = nil
        availability = .disconnected
    }

    deinit {
        timer?.invalidate()
        output?.apply(nil)
    }
}
