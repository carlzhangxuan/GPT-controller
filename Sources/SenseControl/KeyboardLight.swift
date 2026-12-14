import Combine
import Foundation

enum KeyboardEffect: String, CaseIterable {
    case device = "Keyboard", solid = "Solid", spectrum = "Spectrum", breathe = "Breathe"

    var animated: Bool { self == .spectrum || self == .breathe }

    // The artwork uses the same 16 horizontal color stops as the USB driver.
    func colors(at time: TimeInterval, hue: Double, brightness: Double) -> [LampRGB] {
        let gain = self == .breathe ? 0.56 + 0.44 * cos(time * .pi / 2) : 1
        let level = min(1, max(0, brightness)) * gain * 255
        return (0..<16).map { index in
            let turns = self == .spectrum || self == .device ? Double(index) / 16 - time / 12 : hue
            let rgb = ControllerLight.rainbow(turns)
            func byte(_ v: Float) -> UInt8 { UInt8(clamping: Int((Double(v) * level).rounded())) }
            return LampRGB(byte(rgb.x), byte(rgb.y), byte(rgb.z))
        }
    }
}

// One serial owner of the light interface, independent of input registrations.
// Only one frame may be in flight. Off, sleep and normal termination drain it
// and relinquish the keyboard before returning.
final class KeyboardLight: ObservableObject {
    private let queue = DispatchQueue(label: "SenseControl.AzothLight", qos: .utility)
    private let defaults: UserDefaults
    private let openLamp: () throws -> AzothLamp
    private var lamp: AzothLamp? // queue only
    private var timer: Timer?
    private var generation = 0
    private var busy = false
    private var dirty = false
    private var activePort: String?
    private var started = ProcessInfo.processInfo.systemUptime
    private var testUntil: TimeInterval?
    private var enabled = false
    private enum Storage {
        static let effect = "azoth.light.effect"
        static let brightness = "azoth.light.level"
        static let hue = "azoth.light.hue"
    }

    @Published var effect: KeyboardEffect {
        didSet {
            guard effect != oldValue else { return }
            defaults.set(effect.rawValue, forKey: Storage.effect)
            testUntil = nil
            reset()
        }
    }
    @Published var brightness: Double {
        didSet { defaults.set(brightness, forKey: Storage.brightness); frame() }
    }
    @Published var hue: Double {
        didSet { defaults.set(hue, forKey: Storage.hue); frame() }
    }
    @Published private(set) var status = "Keyboard controls lighting"
    @Published private(set) var failure: LampFailure?
    @Published private(set) var testing = false
    @Published private(set) var colors = KeyboardEffect.device.colors(at: 0, hue: 0, brightness: 1)
    var available: Bool { activePort != nil && enabled }

    init(defaults: UserDefaults = .standard, open: @escaping () throws -> AzothLamp = { try AzothLamp(AzothUSB()) }) {
        self.defaults = defaults
        openLamp = open
        effect = defaults.string(forKey: Storage.effect).flatMap(KeyboardEffect.init(rawValue:)) ?? .device
        func number(_ key: String, _ fallback: Double) -> Double {
            guard let v = defaults.object(forKey: key) as? Double, (0...1).contains(v) else { return fallback }
            return v
        }
        brightness = number(Storage.brightness, 0.7)
        hue = number(Storage.hue, 0.5)
    }

    func update(enabled: Bool, devices: InputSnapshot) {
        let candidates = devices.keyboards.filter {
            $0.id.hasPrefix("usb:0b05:1b3f:") && PeripheralModel.match($0, kind: .keyboard) == .azothExtreme
        }
        let port = candidates.count == 1 ? candidates[0].id : nil
        guard self.enabled != enabled || activePort != port else { return }
        let switchingPorts = activePort != nil && port != nil && activePort != port
        if switchingPorts { release() }
        activePort = port
        self.enabled = enabled
        testUntil = nil
        reset()
    }

    func test() {
        guard available else { return }
        testUntil = testing ? nil : ProcessInfo.processInfo.systemUptime + 8
        reset()
    }

    func retry() { reset() }

    func stop() {
        enabled = false
        testUntil = nil
        testing = false
        status = "Controls off"
        release()
    }

    private func reset() {
        timer?.invalidate()
        timer = nil
        failure = nil
        testing = testUntil != nil
        started = ProcessInfo.processInfo.systemUptime
        guard available, effect != .device || testing else {
            status = !enabled ? "Controls off" : activePort == nil ? "USB connection required" : "Keyboard controls lighting"
            colors = KeyboardEffect.device.colors(at: 0, hue: 0, brightness: 1)
            release()
            return
        }
        status = "Connecting…"
        if effect.animated || testing {
            let tick = Timer(timeInterval: 1 / 12, repeats: true) { [weak self] _ in self?.frame() }
            tick.tolerance = 0.012
            RunLoop.main.add(tick, forMode: .common)
            timer = tick
        }
        frame()
    }

    private func frame() {
        guard failure == nil, available, testing || effect != .device else { return }
        let time = ProcessInfo.processInfo.systemUptime
        if let testUntil, time >= testUntil {
            self.testUntil = nil
            reset()
            return
        }
        guard !busy else { dirty = true; return }
        busy = true
        dirty = false
        let value = (testing ? KeyboardEffect.spectrum : effect).colors(
            at: (time - started) * (testing ? 1.5 : 1), hue: hue, brightness: testing ? 0.8 : brightness)
        let token = generation
        queue.async { [weak self] in
            guard let self else { return }
            var issue: LampFailure?
            do {
                if self.lamp == nil { self.lamp = try self.openLamp() }
                try self.lamp?.show(value)
            } catch {
                issue = error as? LampFailure ?? .write
                self.lamp = nil
            }
            DispatchQueue.main.async { [weak self, issue] in
                guard let self, token == self.generation else { return }
                self.busy = false
                if let issue {
                    self.timer?.invalidate()
                    self.timer = nil
                    self.testUntil = nil
                    self.testing = false
                    self.failure = issue
                    self.status = issue.message
                    return
                }
                self.colors = value
                let label = self.testing ? "Light test" : "USB · 81 lights"
                if self.status != label { self.status = label }
                if self.dirty { self.frame() }
            }
        }
    }

    private func release() {
        timer?.invalidate()
        timer = nil
        generation &+= 1
        dirty = false
        busy = false
        let failed = queue.sync {
            defer { lamp = nil }
            do { try lamp?.restore(); return false }
            catch { return true }
        }
        if failed { failure = .restore; status = LampFailure.restore.message }
    }
}
