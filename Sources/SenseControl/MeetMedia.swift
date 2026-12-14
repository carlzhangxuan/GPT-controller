import Carbon.HIToolbox
import ControllerCore
import Foundation

enum MeetDevice {
    case mic, camera
    var name: String { self == .mic ? "Microphone" : "Camera" }
    var action: PadAction { self == .mic ? .meetMic : .meetCamera }
    var shortcut: Shortcut {
        Shortcut(KeyStroke(self == .mic ? kVK_ANSI_D : kVK_ANSI_E, .maskCommand))
    }
}

extension PadAction {
    var meetDevice: MeetDevice? {
        switch self {
        case .meetMic, .meetHoldMic: return .mic
        case .meetCamera, .meetHoldCamera: return .camera
        default: return nil
        }
    }
    var temporary: Bool { self == .meetHoldMic || self == .meetHoldCamera }
}

protocol MeetMediaTarget {
    func initialState(_ device: MeetDevice) -> Bool?
    func readState(_ device: MeetDevice) -> Bool?
    // Revalidate the original room and current label before each toggle.
    func setDevice(_ device: MeetDevice, on: Bool, restoring: Bool) -> Bool
}

// One independent session per device. The label can change after a very quick
// release, so wait for evidence of "on" before attempting to restore "off".
final class MeetMediaControl {
    private let device: MeetDevice
    private let later: (@escaping () -> Void) -> Void
    private let report: (String, Bool) -> Void
    private var target: MeetMediaTarget?
    private var owner: ChatInput?
    private var temporary = false
    private var requestedOn = false
    private var confirmedOn = false
    private var generation = 0
    var active: Bool { target != nil }

    init(_ device: MeetDevice, report: @escaping (String, Bool) -> Void,
        later: @escaping (@escaping () -> Void) -> Void = { work in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08, execute: work)
        }) {
        self.device = device
        self.report = report
        self.later = later
    }

    func press(_ key: PadKey, temporary: Bool, in room: MeetMediaTarget) {
        press(source: .pad(key), temporary: temporary, in: room)
    }

    func press(source: ChatInput, temporary: Bool, in room: MeetMediaTarget) {
        if active {
            // A tap on the matching shoulder button can end a temporary hold.
            if !temporary { release() }
            return
        }
        guard let on = room.initialState(device) else {
            report("\(device.name) unavailable in Meet.", false)
            return
        }
        guard !temporary || !on else { return }
        guard room.setDevice(device, on: !on, restoring: false) else {
            report("\(device.name) changed or unavailable. Check Meet.", false)
            return
        }
        self.temporary = temporary
        requestedOn = !on
        confirmedOn = false
        target = room
        owner = temporary ? source : nil
        generation &+= 1
        schedule(14)
    }

    func release(_ key: PadKey) { release(source: .pad(key)) }

    func release(source: ChatInput) {
        guard owner == source else { return }
        release()
    }

    // Rebuilding desktop registrations can discard their pending up events.
    // A controller hold still receives its own release and must survive this.
    func releaseDesktopHold() {
        guard case .desktop = owner else { return }
        release()
    }

    func release() {
        guard owner != nil else { return }
        owner = nil
        generation &+= 1
        check(14)
    }

    private func schedule(_ attempts: Int) {
        let id = generation
        later { [weak self] in
            guard let self, self.generation == id else { return }
            self.check(attempts)
        }
    }

    private func check(_ attempts: Int) {
        guard let target else { return }
        let state = target.readState(device)
        if temporary && requestedOn && state == true {
            confirmedOn = true
            if owner != nil {
                report("\(device.name) on · Release to turn off", false)
                return
            }
            guard target.setDevice(device, on: false, restoring: true) else {
                finish("Check Meet now. \(device.name) may still be on.", warning: true)
                return
            }
            requestedOn = false
            schedule(14)
        } else if state == requestedOn || (confirmedOn && state == false) {
            finish("\(device.name) \(state == true ? "on" : "off").")
        } else if attempts > 0 {
            schedule(attempts - 1)
        } else if owner != nil {
            // If Chrome responds late, release must still check the original device.
            report("\(device.name) change unconfirmed. Check Meet.", true)
        } else if temporary && state == false {
            finish("\(device.name) off.")
        } else {
            finish("Check Meet now. \(device.name) change unconfirmed.", warning: true)
        }
    }

    private func finish(_ message: String, warning: Bool = false) {
        generation &+= 1
        owner = nil
        target = nil
        report(message, warning)
    }
}
