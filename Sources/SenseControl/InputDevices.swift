import Combine
import Foundation

enum InputKind: String, CaseIterable, Identifiable {
    case controller = "Controller"
    case keyboard = "Keyboard"
    case mouse = "Mouse"
    case microphone = "Sound"
    case speaker = "Speaker"
    case camera = "Camera"

    var id: String { rawValue }
    var supportsMapping: Bool { self == .controller || self == .keyboard || self == .mouse }
    var symbol: String {
        switch self {
        case .controller: return "gamecontroller.fill"
        case .keyboard: return "keyboard.fill"
        case .mouse: return "computermouse.fill"
        case .microphone: return "waveform"
        case .speaker: return "speaker.wave.2.fill"
        case .camera: return "video.fill"
        }
    }

    static func selection(_ proposed: Self?, in available: [Self]) -> Self? {
        if let proposed, available.contains(proposed) { return proposed }
        return available.first
    }
}

struct InputSnapshot: Equatable {
    var keyboards: [DesktopHID] = []
    var mice: [DesktopHID] = []
    var cameras: [CameraChoice] = []
    var receivers = false
    var audioOutputName: String?

    func available(controller: Bool, microphone: Bool) -> [InputKind] {
        InputKind.allCases.filter {
            switch $0 {
            case .controller: return controller
            case .keyboard: return !keyboards.isEmpty
            case .mouse: return mice.contains { !$0.isReceiver }
            case .microphone: return microphone || audioOutputName != nil
            case .speaker: return audioOutputName != nil
            case .camera: return !cameras.isEmpty
            }
        }
    }
}

// All reads are transient. Re-enumerate when switching Macs, reconnecting
// peripherals or changing the default input. Never restore presence from disk.
final class InputDevices: ObservableObject {
    @Published private(set) var current = InputSnapshot()
    @Published private(set) var refreshing = false
    var changed: (() -> Void)?
    private let queue = DispatchQueue(label: "SenseControl.input.discovery", qos: .utility)
    private var nextScan = 0.0
    private var lastReceivers: [DesktopHID] = []
    private var nextFullScan = 0.0

    func refresh(force: Bool = false) {
        let now = ProcessInfo.processInfo.systemUptime
        guard !refreshing, force || now >= nextScan else { return }
        nextScan = now + 5
        let previous = current.keyboards + current.mice
        let knownReceivers = lastReceivers
        let full = force || now >= nextFullScan
        refreshing = true
        queue.async { [weak self] in
            let devices = DesktopHID.inventory()
            let receivers = devices.mice.filter(\.isReceiver)
            let physical = devices.mice.filter { !$0.isReceiver }
            let scanAll = full || knownReceivers != receivers
            let paired = BoltDevice.inventory(receivers: receivers, recheck: scanAll ? nil : previous)
            let next = InputSnapshot(keyboards: devices.keyboards + paired.keyboards, mice: physical + paired.mice,
                cameras: CameraChoice.available(), receivers: !receivers.isEmpty)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.lastReceivers = receivers
                if scanAll { self.nextFullScan = now + 30 }
                self.refreshing = false
                if next != self.current {
                    self.current = next
                    self.changed?()
                }
            }
        }
    }
}
