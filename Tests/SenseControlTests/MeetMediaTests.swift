import ControllerCore
import XCTest
@testable import SenseControl

final class MeetMediaTests: XCTestCase {
    final class Room: MeetMediaTarget {
        var states: [MeetDevice: Bool] = [.mic: false, .camera: false]
        var commands = [String]()
        var pending = [() -> Void]()
        var reports = [String]()
        var delayed = false
        func initialState(_ device: MeetDevice) -> Bool? { states[device] }
        func readState(_ device: MeetDevice) -> Bool? { states[device] }
        func setDevice(_ device: MeetDevice, on: Bool, restoring: Bool) -> Bool {
            guard states[device] == !on else { return false }
            XCTAssertFalse(restoring && on)
            commands.append("\(device.name) \(on ? "on" : "off")")
            if !delayed { states[device] = on }
            return true
        }
        func control(_ device: MeetDevice) -> MeetMediaControl {
            MeetMediaControl(device, report: { message, _ in self.reports.append(message) },
                later: { self.pending.append($0) })
        }
        func flush() { while !pending.isEmpty { pending.removeFirst()() } }
    }
    let pairs: [(MeetDevice, PadKey, PadKey)] = [(.mic, .r1, .r2), (.camera, .l1, .l2)]

    func testShoulderTapTogglesOnceAndReleaseDoesNothing() {
        var prefs = Preferences()
        prefs.application = .googleMeet
        for (device, tap, hold) in pairs {
            XCTAssertEqual(prefs[tap].meetDevice, device)
            XCTAssertEqual(prefs[hold].meetDevice, device)
            XCTAssertFalse(prefs[tap].temporary)
            XCTAssertTrue(prefs[hold].temporary)
            XCTAssertEqual(device.shortcut.text, device == .mic ? "Cmd+D" : "Cmd+E")
            let room = Room()
            let control = room.control(device)
            for expected in [true, false] {
                control.press(tap, temporary: false, in: room)
                control.release(tap)
                room.flush()
                XCTAssertEqual(room.states[device], expected)
            }
            XCTAssertEqual(room.commands, ["\(device.name) on", "\(device.name) off"])
        }
    }

    func testAlreadyOnIsUntouchedEvenIfUserTurnsOffBeforeRelease() {
        for (device, _, hold) in pairs {
            let room = Room()
            let control = room.control(device)
            room.states[device] = true
            control.press(hold, temporary: true, in: room)
            XCTAssertFalse(control.active)
            room.states[device] = false
            control.release(hold)
            room.flush()
            XCTAssertTrue(room.commands.isEmpty)
        }
    }

    func testTriggersCanOverlapAndReleaseIndependently() {
        let room = Room()
        let mic = room.control(.mic), camera = room.control(.camera)
        mic.press(.r2, temporary: true, in: room)
        camera.press(.l2, temporary: true, in: room)
        room.flush()
        mic.release(.l2)
        camera.release(.l2)
        room.flush()
        XCTAssertEqual(room.states, [.mic: true, .camera: false])
        mic.release(.r2)
        mic.release(.r2)
        room.flush()
        XCTAssertEqual(room.commands, ["Microphone on", "Camera on", "Camera off", "Microphone off"])
    }

    func testOnlyTheFirstSourceCanEndTheTemporaryHold() {
        for (device, _, key) in pairs {
            let sources: [ChatInput] = [.pad(key), .desktop(.key(2)), .desktop(.mouse(2))]
            for owner in sources {
                let room = Room()
                let control = room.control(device)
                control.press(source: owner, temporary: true, in: room)
                for other in sources where other != owner {
                    control.press(source: other, temporary: true, in: room)
                    control.release(source: other)
                }
                room.flush()
                XCTAssertEqual(room.commands, ["\(device.name) on"])
                XCTAssertTrue(control.active)
                control.release(source: owner)
                control.release(source: owner)
                room.flush()
                XCTAssertEqual(room.commands, ["\(device.name) on", "\(device.name) off"])
                XCTAssertFalse(control.active)
            }
        }
    }

    func testReconfiguringDesktopTriggersLeavesControllerMediaAlone() {
        let room = Room()
        let mic = room.control(.mic), camera = room.control(.camera)
        mic.press(.r2, temporary: true, in: room)
        camera.press(source: .desktop(.mouse(3)), temporary: true, in: room)
        room.flush()
        mic.releaseDesktopHold()
        camera.releaseDesktopHold()
        room.flush()
        XCTAssertEqual(room.states, [.mic: true, .camera: false])
        camera.press(.l2, temporary: true, in: room)
        camera.release(source: .desktop(.mouse(3)))
        room.flush()
        XCTAssertEqual(room.states, [.mic: true, .camera: true])
        camera.release(.l2)
        mic.release(.r2)
        room.flush()
        XCTAssertEqual(room.states, [.mic: false, .camera: false])
    }

    func testDesktopTeardownRestoresDelayedHoldButKeepsExplicitToggle() {
        let room = Room()
        let mic = room.control(.mic), camera = room.control(.camera)
        room.delayed = true
        mic.press(source: .desktop(.key(3)), temporary: true, in: room)
        camera.press(source: .desktop(.mouse(3)), temporary: false, in: room)
        mic.releaseDesktopHold()
        camera.releaseDesktopHold()
        room.delayed = false
        room.states = [.mic: true, .camera: true]
        room.flush()
        XCTAssertEqual(room.commands, ["Microphone on", "Camera on", "Microphone off"])
        XCTAssertFalse(mic.active)
        XCTAssertFalse(camera.active)
    }

    func testFastReleaseWaitsForDelayedOnAndNeverOpensTwice() {
        for (device, _, hold) in pairs {
            let room = Room()
            let control = room.control(device)
            room.delayed = true
            control.press(hold, temporary: true, in: room)
            control.release(hold)
            XCTAssertEqual(room.commands, ["\(device.name) on"])
            room.delayed = false
            room.states[device] = true
            room.flush()
            XCTAssertEqual(room.commands, ["\(device.name) on", "\(device.name) off"])
            XCTAssertFalse(control.active)
        }
    }

    func testManualOffWhileHeldDoesNotReopenOnRelease() {
        for (device, _, hold) in pairs {
            let room = Room()
            let control = room.control(device)
            control.press(hold, temporary: true, in: room)
            room.flush()
            room.states[device] = false
            control.release(hold)
            room.flush()
            XCTAssertEqual(room.commands.count, 1)
            XCTAssertFalse(control.active)
        }
    }

    func testInterruptionRestoresOnlyOwnedDeviceAndNoOtherTab() {
        let original = Room(), different = Room()
        let mic = original.control(.mic)
        mic.press(.r2, temporary: true, in: original)
        mic.release()
        original.flush()
        XCTAssertEqual(original.states[.mic], false)
        mic.press(.r2, temporary: true, in: original)
        original.flush()
        original.states[.mic] = nil
        mic.press(.r2, temporary: true, in: different)
        mic.release()
        original.flush()
        XCTAssertTrue(original.reports.last?.contains("Check Meet now") == true)
        XCTAssertEqual(original.commands.count, 3)
        XCTAssertTrue(different.commands.isEmpty)
    }

    func testDeviceUnavailableOrOpenRequestIgnored() {
        let room = Room()
        let cam = room.control(.camera)
        room.states[.camera] = nil
        cam.press(.l2, temporary: true, in: room)
        XCTAssertTrue(room.commands.isEmpty)
        room.states[.camera] = false
        room.delayed = true
        cam.press(.l2, temporary: true, in: room)
        room.flush()
        cam.release()
        room.flush()
        XCTAssertEqual(room.commands, ["Camera on"])
        XCTAssertFalse(cam.active)
    }
}
