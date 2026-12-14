import AppKit
import Combine
import GlowCore

/// Owns the serial descriptor exclusively on one queue. At most one frame can
/// be pending. Disconnect drains that frame before sending the final blackout.
private final class Transport {
    let queue = DispatchQueue(label: "SenseGlow.USB", qos: .userInitiated)
    private var port: StripPort?

    func connect(_ target: StripDevice) throws {
        guard StripDevice.find() == [target] else { throw StripPortError.unavailable }
        let device = try StripPort(path: target.path)
        guard StripDevice.find() == [target] else { throw StripPortError.unavailable }
        try device.identify()
        port = device
    }

    func write(_ frame: StripFrame) throws {
        guard let port else { throw StripPortError.unavailable }
        try port.send(frame.bytes)
    }

    func stop(blackout: Bool) {
        queue.sync {
            if blackout { try? port?.send(StripFrame.off.bytes) }
            port?.close()
            port = nil
        }
    }
}

/// Only the canvas and the small level meter observe streaming updates.
/// Keep the latest values while hidden without invalidating any SwiftUI views.
final class LightPreview: ObservableObject {
    @Published private(set) var frame = StripFrame.off
    @Published private(set) var level = 0.0
    private var latest = StripFrame.off
    private var meter = 0.0
    private var lastDraw = -1.0
    var visible = false {
        didSet { if visible && !oldValue { publish() } }
    }

    func accept(_ frame: StripFrame, level: Double, now: Double, animated: Bool) {
        latest = frame
        meter = level
        guard visible, !animated || now - lastDraw >= 0.072 else { return }
        lastDraw = now
        publish()
    }

    private func publish() {
        if frame != latest { frame = latest }
        if level != meter { level = meter }
    }
}

final class Session: ObservableObject {
    enum State: Equatable {
        case missing, multiple, busy, ready, connecting, connected, unknown, failed
        var label: String {
            switch self {
            case .missing: return "No USB strip"
            case .multiple: return "Multiple ports"
            case .busy: return "In use"
            case .ready: return "USB available"
            case .connecting: return "Checking…"
            case .connected: return "Connected"
            case .unknown: return "Unrecognized"
            case .failed: return "Link lost"
            }
        }
    }

    @Published private(set) var state: State = .missing
    @Published private(set) var powered = false
    @Published private(set) var testing = false
    let preview = LightPreview()
    @Published private(set) var testStage = 0
    @Published var settings: GlowSettings {
        didSet {
            guard settings != oldValue else { return }
            if let data = try? JSONEncoder().encode(settings.sanitized()) {
                UserDefaults.standard.set(data, forKey: "lighting")
            }
            if !testing { render() }
        }
    }
    let live = LiveSync()
    private let usb = Transport()
    private var candidate: StripDevice?
    private var timer: Timer?
    private var discovery: Timer?
    private var generation = 0
    private var writing = false
    private var needsFrame = false
    private var testStart: Double?
    private var started = 0.0
    private var sleeping: StripDevice?
    private var now: Double { ProcessInfo.processInfo.systemUptime }
    var changed: () -> Void = {}
    var connected: Bool { state == .connected }
    var canConnect: Bool { candidate != nil && !connected && state != .connecting && !vendorRunning }
    private var vendorRunning: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: "com.example.Skydimo").isEmpty
    }

    init() {
        settings = UserDefaults.standard.data(forKey: "lighting")
            .flatMap { try? JSONDecoder().decode(GlowSettings.self, from: $0) }?.sanitized() ?? GlowSettings()
        live.didChange = { [weak self] in
            self?.restart()
            self?.changed()
        }
        render()
    }

    func toggleSync() {
        if live.active { live.stop() }
        else if connected && powered && !testing { live.start() }
    }

    func start() {
        refresh()
        discovery = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.refresh() }
        discovery?.tolerance = 0.4
    }

    func refresh() {
        live.refreshDevices()
        let found = StripDevice.find()
        if connected, let candidate, found.contains(candidate) { return }
        let next = found.count == 1 ? found.first : nil
        let replaced = candidate != next
        if replaced && (connected || state == .connecting) { stop(blackout: false) }
        candidate = next
        guard !connected && state != .connecting else { return }
        let previous = state
        if next == nil { state = found.isEmpty ? .missing : .multiple }
        else if vendorRunning { state = .busy }
        else if replaced || ![.unknown, .failed].contains(state) { state = .ready }
        if previous != state { changed() }
    }

    func connect() {
        refresh()
        guard canConnect, let candidate else { return }
        state = .connecting
        changed()
        generation &+= 1
        let token = generation
        usb.queue.async { [weak self, usb] in
            let outcome = Result { try usb.connect(candidate) }
            DispatchQueue.main.async { [weak self] in
                guard let self, token == self.generation else { return }
                switch outcome {
                case .success:
                    self.state = .connected
                    self.powered = true
                    self.started = self.now
                    self.restart()
                case .failure(let failure):
                    let reason = failure as? StripPortError
                    self.state = reason == .busy ? .busy : reason == .notRecognized ? .unknown : .failed
                }
                self.changed()
            }
        }
    }

    func togglePower() {
        guard connected else { return }
        testStart = nil
        testing = false
        live.stop(notify: false)
        powered.toggle()
        restart()
        changed()
    }

    func test() {
        guard connected && powered && !live.active else { return }
        testing.toggle()
        testStart = testing ? now : nil
        restart()
    }

    func effectChanged() {
        started = now
        restart()
        changed()
    }

    private func restart() {
        timer?.invalidate()
        timer = nil
        if connected {
            let motion = powered && !testing && (live.active || settings.effect != .solid)
            let interval = motion ? 1.0 / 24 : (testing ? 0.10 : 0.8)
            let t = Timer(timeInterval: interval, repeats: true) { [weak self] _ in self?.render() }
            t.tolerance = interval * 0.08
            RunLoop.main.add(t, forMode: .common)
            timer = t
        }
        render()
    }

    private func render() {
        let next: StripFrame
        if let testStart {
            let elapsed = now - testStart
            guard let testFrame = StripFrame.test(at: elapsed) else {
                self.testStart = nil
                testing = false
                restart()
                return
            }
            let stage = Int(elapsed / 4)
            if stage != testStage { testStage = stage }
            next = testFrame
        } else if powered, let synced = live.nextFrame(settings: settings, now: now) {
            next = synced
        } else {
            next = connected && !powered ? .off : .render(settings, seconds: connected ? now - started : 0)
        }
        preview.accept(next, level: live.level, now: now, animated:
            connected && powered && !testing && (live.active || settings.effect != .solid))
        guard connected else { return }
        if writing { needsFrame = true; return }
        needsFrame = false
        writing = true
        let token = generation
        usb.queue.async { [weak self, usb] in
            let success = (try? usb.write(next)) != nil
            DispatchQueue.main.async { [weak self] in
                guard let self, token == self.generation else { return }
                self.writing = false
                if !success {
                    self.stop(blackout: false)
                    self.state = .failed
                    self.changed()
                } else if self.needsFrame {
                    self.render()
                }
            }
        }
    }

    func stop(blackout: Bool = true) {
        live.stop(notify: false)
        generation &+= 1
        timer?.invalidate()
        timer = nil
        usb.stop(blackout: blackout && connected)
        writing = false
        needsFrame = false
        powered = false
        testing = false
        testStart = nil
        state = .ready
        render()
        changed()
    }

    func releasePort() {
        stop()
        refresh()
    }

    func sleep() {
        sleeping = connected && powered ? candidate : nil
        if connected || state == .connecting { stop() }
    }

    func wake() {
        refresh()
        if let sleeping, sleeping == candidate && canConnect { connect() }
        sleeping = nil
    }

    func quit() {
        discovery?.invalidate()
        stop()
        live.finishCleanup()
    }
}
