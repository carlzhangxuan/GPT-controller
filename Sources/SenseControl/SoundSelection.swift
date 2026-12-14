import Combine
import CoreAudio

/// A local selection is a preview until Make default is explicitly pressed.
/// Keep a disconnected selection empty instead of testing a different device.
struct SoundSelection<Port: SoundPort> {
    typealias Device = SoundDevice<Port>
    private(set) var devices: [Device] = []
    private(set) var system: Device?
    private var pinned: Device?
    private(set) var levels: Device.State?
    private(set) var failed = false

    var selected: Device? {
        guard let pinned else { return system }
        return devices.first { $0.uid == pinned.uid && $0.id == pinned.id }
    }

    var missing: Bool { pinned != nil && selected == nil }

    mutating func update(devices: [Device], defaultID: AudioDeviceID?,
                         read: (Device) -> Device.State? = { $0.read() }) {
        self.devices = devices
        system = devices.first { $0.id == defaultID }
        levels = selected.flatMap(read)
    }

    mutating func refresh() {
        update(devices: Device.available(), defaultID: Device.defaultID)
    }

    mutating func choose(_ id: AudioDeviceID, read: (Device) -> Device.State? = { $0.read() }) {
        guard let device = devices.first(where: { $0.id == id }) else { return }
        failed = false
        pinned = device == system ? nil : device
        levels = read(device)
    }

    mutating func apply(_ change: Device.Change, to device: Device) {
        // If following the Mac default, recheck it before sending a slider value.
        let sameTarget = pinned != nil || Device.defaultID == system?.id
        failed = !sameTarget || !device.apply(change, selected: selected)
        refresh()
        if !failed && selected == system { pinned = nil }
    }
}

final class OutputCheck: ObservableObject {
    enum State: Equatable { case idle, playing, sent, failed }
    @Published private(set) var state = State.idle
    @Published private(set) var reading = SoundReading()
    var running: Bool { state == .playing }
    private let player: TonePlayer
    private var generation = 0

    init(player: TonePlayer = OutputTone()) { self.player = player }

    func start(_ device: OutputDevice) {
        guard !running else { return }
        generation &+= 1
        let token = generation
        reading = SoundReading()
        state = .playing
        player.start(device, level: { [weak self] rms, peak in
            guard let self, token == self.generation, self.running else { return }
            self.reading.push(rms, peak)
        }) { [weak self] sent in
            guard let self, token == self.generation, self.running else { return }
            self.reading = SoundReading()
            self.state = sent ? .sent : .failed
        }
    }

    func cancel() {
        generation &+= 1
        if running { player.stop() }
        reading = SoundReading()
        state = .idle
    }
}
