import Combine
import ControllerCore
import GameController

/// A display-only feed. It never dispatches a binding or changes the active profile.
final class ControllerDisplay: ObservableObject {
    @Published var visible = true
    @Published private(set) var info: DualSenseInfo?
    @Published var manual: PadColor?
    @Published private(set) var reading = false
    @Published private(set) var name: String?
    @Published private(set) var charge: Int?
    @Published private(set) var charging = false
    @Published private(set) var triggers = SIMD2<Float>.zero
    @Published private(set) var sticks = SIMD4<Float>.zero
    private var generation = 0
    private static let probeQueue = DispatchQueue(label: "SenseControl.deviceInfo", qos: .utility)
    private let probe: () -> DualSenseInfo?

    init(probe: @escaping () -> DualSenseInfo? = { DualSenseInfo.read() }) {
        self.probe = probe
    }

    var model: DualSenseInfo.Model {
        info?.model ?? (name?.localizedCaseInsensitiveContains("Edge") == true ? .edge : .standard)
    }

    func connect(_ name: String?) {
        self.name = name
        manual = nil
        charge = nil
        charging = false
        resetInput()
        refreshInfo()
    }

    func refreshInfo() {
        generation &+= 1
        info = nil
        reading = name != nil
        guard reading else { return }
        let request = generation
        Self.probeQueue.async { [weak self, probe] in
            let details = probe()
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == request else { return }
                self.info = details
                self.reading = false
            }
        }
    }

    static func percent(_ level: Float, _ state: GCDeviceBattery.State) -> Int? {
        if state == .full { return 100 }
        guard (0...1).contains(level), state != .unknown || level > 0 else { return nil }
        return Int((level * 100).rounded())
    }

    func updateBattery(_ battery: GCDeviceBattery?) {
        let value = battery.flatMap { Self.percent($0.batteryLevel, $0.batteryState) }
        let plugged = battery?.batteryState == .charging
        if charge != value { charge = value }
        if charging != plugged { charging = plugged }
    }

    func resetInput() {
        triggers = .zero
        sticks = .zero
    }

    func trigger(_ key: PadKey, _ value: Float) {
        guard key == .l2 || key == .r2 else { return }
        let index = key == .l2 ? 0 : 1
        let bounded = value.isFinite ? min(1, max(0, value)) : 0
        let level = (bounded * 64).rounded() / 64
        if triggers[index] != level { triggers[index] = level }
    }

    func stick(_ left: Bool, _ axis: Stick) {
        let index = left ? 0 : 2
        var next = sticks
        let radius = hypot(axis.x, axis.y)
        let scale = radius.isFinite && radius > 0.08 ? 1 / max(1, radius) : 0
        next[index] = scale == 0 ? 0 : Float((axis.x * scale * 64).rounded() / 64)
        next[index + 1] = scale == 0 ? 0 : Float((axis.y * scale * 64).rounded() / 64)
        if next != sticks { sticks = next }
    }
}
