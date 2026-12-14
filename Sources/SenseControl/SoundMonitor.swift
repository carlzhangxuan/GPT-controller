import Foundation

/// Manual, process-local monitoring is independent of the five-second test.
/// Bind to one UID until Stop. Neither navigation nor a new default can retarget it.
final class SoundMonitor: ObservableObject {
    enum State: Equatable { case off, starting, live, denied, failed }
    @Published private(set) var state = State.off
    @Published private(set) var reading = SoundReading()
    private(set) var input: MacInput?
    var running: Bool { state == .starting || state == .live }

    private let request: (@escaping (Bool) -> Void) -> Void
    private let available: (String) -> Bool
    private let makeMeter: () -> InputMeter
    private var meter: InputMeter?
    private var generation = 0

    init(request: @escaping (@escaping (Bool) -> Void) -> Void = MicrophoneCheck.requestAccess,
         available: @escaping (String) -> Bool = { uid in InputDevice.available().contains { $0.uid == uid } },
         makeMeter: @escaping () -> InputMeter = { LocalMeter(expectedDefaultUID: nil, continuous: true) }) {
        self.request = request
        self.available = available
        self.makeMeter = makeMeter
    }

    deinit { meter?.stop() }

    func start(_ device: MacInput) {
        guard !running else { return }
        guard available(device.uid) else { return end(.failed) }
        generation &+= 1
        let token = generation
        input = device
        state = .starting
        request { [weak self] allowed in
            guard let self, token == self.generation, self.meter == nil else { return }
            guard allowed else { return self.end(.denied) }
            guard self.available(device.uid) else { return self.end(.failed) }
            let meter = self.makeMeter()
            self.meter = meter
            meter.start(device.uid) { [weak self] event in
                guard let self, token == self.generation else { return }
                switch event {
                case .started: break
                case .level(let db, let peak):
                    guard db.isFinite || db == -.infinity else { return }
                    self.reading.push(Double(db), Double(peak ?? db))
                    if self.state != .live { self.state = .live }
                case .finished, .failed: self.end(.failed)
                }
            }
        }
    }

    func stop() { end(.off) }

    private func end(_ newState: State) {
        generation &+= 1
        meter?.stop()
        meter = nil
        input = nil
        reading = SoundReading()
        state = newState
    }
}
