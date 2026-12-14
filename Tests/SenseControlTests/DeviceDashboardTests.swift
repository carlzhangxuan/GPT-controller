import XCTest
@testable import SenseControl

final class DeviceDashboardTests: XCTestCase {
    private let keyboard = DesktopHID(id: "keyboard", name: "Keyboard", transport: "USB", isReceiver: false)
    private let mouse = DesktopHID(id: "mouse", name: "Mouse", transport: "Bluetooth", isReceiver: false)

    func testNoDevicesDisablesEverySectionIncludingStaleSelections() {
        let none = InputSnapshot().available(controller: false, microphone: false)
        XCTAssertTrue(none.isEmpty)
        for kind in InputKind.allCases { XCTAssertNil(InputKind.selection(kind, in: none)) }
        let receiver = DesktopHID(id: "receiver", name: "Receiver", transport: "USB", isReceiver: true)
        XCTAssertTrue(InputSnapshot(mice: [receiver], receivers: true)
            .available(controller: false, microphone: false).isEmpty)
    }

    func testRemovalPreservesOtherDevicesAndPicksAnAvailableInspector() {
        var inputs = InputSnapshot(keyboards: [keyboard], mice: [mouse, mouse],
            cameras: [CameraChoice(id: "cam", name: "Camera")], audioOutputName: "USB DAC")
        XCTAssertEqual(inputs.available(controller: true, microphone: true), InputKind.allCases)
        inputs.mice = []
        let available = inputs.available(controller: false, microphone: true)
        XCTAssertEqual(available, [.keyboard, .microphone, .speaker, .camera])
        XCTAssertEqual(InputKind.selection(.mouse, in: available), .keyboard)
        XCTAssertEqual(InputKind.selection(.camera, in: available), .camera)
    }

    func testSpeakerIsADeviceAndGlobalSettingButNotAMappingTarget() {
        XCTAssertEqual(InputKind.allCases, [.controller, .keyboard, .mouse, .microphone, .speaker, .camera])
        XCTAssertEqual(InputKind.speaker.rawValue, "Speaker")
        XCTAssertEqual(SettingsSection.allCases.filter { $0 == .speaker }.count, 1)
        XCTAssertEqual(SettingsSection.speaker.rawValue, InputKind.speaker.rawValue)
        for profile in ApplicationProfile.allCases {
            let bindable = profile.inputKinds.filter(\.supportsMapping)
            XCTAssertEqual(bindable, [.controller, .keyboard, .mouse])
            XCTAssertEqual(InputKind.selection(.speaker, in: bindable), .controller)
        }
    }

    func testGlobalSettingsMirrorDeviceOrderAndIncludeAllSixCategories() {
        let snapshot = InputSnapshot(
            keyboards: [DesktopHID(id: "USB:0b05:1b3f", name: "ROG Azoth Extreme", transport: "USB", isReceiver: false)],
            mice: [DesktopHID(id: "Bluetooth:046d:0001", name: "MX Master 4", transport: "Bluetooth", isReceiver: false)],
            cameras: [CameraChoice(id: "cam", name: "Camera")], audioOutputName: "USB DAC")
        let sections = SettingsSection.available(in: snapshot, controller: true, microphone: true, speaker: .system)
        XCTAssertEqual(sections, [.general, .controller, .keyboard, .mouse, .sound, .speaker, .camera])
        XCTAssertEqual(sections, SettingsSection.allCases)
        XCTAssertEqual(sections.dropFirst().map(\.rawValue), InputKind.allCases.map(\.rawValue))
        XCTAssertEqual(SettingsSection.sound.symbol, InputKind.microphone.symbol)
        XCTAssertEqual(SettingsSection.camera.symbol, InputKind.camera.symbol)
    }

    func testGlobalSoundTracksLiveInputAndOutputSeparatelyFromSpeakerPreference() {
        var snapshot = InputSnapshot()
        func sections(mic: Bool = false, speaker: SpeakerChoice = .system) -> [SettingsSection] {
            SettingsSection.available(in: snapshot, controller: false, microphone: mic, speaker: speaker)
        }
        XCTAssertEqual(sections(), [.general])
        XCTAssertEqual(sections(mic: true), [.general, .sound])
        snapshot.audioOutputName = "USB DAC"
        XCTAssertEqual(sections(), [.general, .sound, .speaker])
        snapshot.audioOutputName = nil
        XCTAssertEqual(sections(speaker: .device("unplugged")), [.general, .speaker])
        XCTAssertEqual(sections(), [.general])
    }

    func testGlobalCameraTracksHotPlugIndependentlyOfProfileAndUnsupportedPeripherals() {
        var snapshot = InputSnapshot(keyboards: [keyboard], mice: [mouse])
        func sections() -> [SettingsSection] {
            SettingsSection.available(in: snapshot, controller: true, microphone: false, speaker: .system)
        }
        XCTAssertEqual(sections(), [.general, .controller])
        snapshot.cameras = [CameraChoice(id: "cam", name: "Camera")]
        XCTAssertFalse(ApplicationProfile.appleMusic.inputKinds.contains(.camera))
        XCTAssertEqual(sections(), [.general, .controller, .camera])
        snapshot.cameras = []
        XCTAssertEqual(sections(), [.general, .controller])
    }

    func testSpeakerSelectionSurvivesProfileSwitchUntilOutputDisconnects() {
        var snapshot = InputSnapshot(keyboards: [keyboard], audioOutputName: "USB DAC")
        var selection: InputKind? = .speaker
        for profile in [ApplicationProfile.chatGPT, .appleMusic, .googleMeet, .voiceInput] {
            let available = profile.availableInputs(in: snapshot, controller: false, microphone: true)
            selection = InputKind.selection(selection, in: available)
            XCTAssertEqual(selection, .speaker)
        }
        snapshot.audioOutputName = nil
        for profile in ApplicationProfile.allCases {
            let available = profile.availableInputs(in: snapshot, controller: false, microphone: true)
            XCTAssertFalse(available.contains(.speaker))
            XCTAssertEqual(InputKind.selection(selection, in: available), .keyboard)
        }
    }

    func testNoHotkeysUntilAssignedAndUnavailableHardwareNeverClaimsEvents() {
        var p = Preferences()
        func plan(_ keyboard: Bool = true, _ mouse: Bool = true) -> DesktopPlan {
            DesktopPlan(prefs: p, keymap: ChatKeymap(), keyboardPresent: keyboard, mousePresent: mouse)
        }
        XCTAssertTrue(plan().empty)
        p.assign(.talk, to: .key(0))
        p.assign(.send, to: .mouse(3))
        XCTAssertEqual(plan().keys, [0])
        XCTAssertEqual(plan().mouse, [3])
        XCTAssertTrue(plan(false, true).keys.isEmpty)
        XCTAssertTrue(plan(true, false).mouse.isEmpty)
        p.enabled = false
        XCTAssertTrue(plan().empty)
        p.enabled = true
        for app in [ApplicationProfile.googleMeet, .voiceInput] {
            p.application = app
            XCTAssertTrue(plan().empty)
            p.assign(.cancel, to: .mouse(3))
        }
        p.application = .chatGPT
        XCTAssertEqual(p.desktopAction(.mouse(3)), .send)
    }

    func testBindingsSurviveRelaunchAndResetPerDeviceOnly() throws {
        var p = Preferences()
        let old = try JSONEncoder().encode(p)
        XCTAssertFalse(String(decoding: old, as: UTF8.self).contains("desktopBindings"))
        p = try JSONDecoder().decode(Preferences.self, from: old)
        let originalProfile = try p.exportActiveProfile()
        p.assign(.talk, to: .mouse(2))
        p.assign(.steer, to: .key(13))
        XCTAssertEqual(try p.exportActiveProfile(), originalProfile)
        p = try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(p))
        XCTAssertEqual(p.desktopAction(.mouse(2)), .talk)
        p.restoreDesktop(mouse: true)
        XCTAssertEqual(p.desktopAction(.mouse(2)), .none)
        XCTAssertEqual(p.desktopAction(.key(13)), .steer)
        p.restoreDesktop(mouse: false)
        XCTAssertNil(p.desktopBindings)
        XCTAssertEqual(p[.r2], .talk)
    }

    func testUntrustedStoredBindingsCannotClaimPrimaryClicksOrTriggerMeet() {
        var p = Preferences()
        p.desktopBindings = ["key.0": .meetJoin, "key.65535": .send, "mouse.0": .send, "mouse.1": .talk,
            "mouse.2": .open, "mouse.3": .modelLayer]
        let plan = DesktopPlan(prefs: p, keymap: ChatKeymap(), keyboardPresent: true, mousePresent: true)
        XCTAssertTrue(plan.empty)
    }

    func testOutgoingShortcutCannotFeedIntoCustomHotkey() {
        var p = Preferences()
        p.assign(.talk, to: .key(0))
        p.setShortcut(Shortcut(accelerator: "Ctrl+Option+A"), for: .talk)
        let plan = DesktopPlan(prefs: p, keymap: ChatKeymap(), keyboardPresent: true, mousePresent: true)
        XCTAssertTrue(plan.keys.isEmpty)
        XCTAssertEqual(plan.conflicts, [.key(0)])
    }

    func testDictationOwnershipDoesNotCrossDevices() throws {
        var gate = VoiceGate()
        let first = try XCTUnwrap(gate.start(source: .desktop(.mouse(2))))
        XCTAssertTrue(gate.didBegin(first))
        XCTAssertFalse(gate.release(.r2))
        XCTAssertFalse(gate.release(source: .desktop(.key(2))))
        XCTAssertEqual(gate.phase, .listening)
        XCTAssertTrue(gate.release(source: .desktop(.mouse(2))))
        gate.reset()
        let second = try XCTUnwrap(gate.start(.r2))
        XCTAssertTrue(gate.didBegin(second))
        XCTAssertFalse(gate.release(source: .desktop(.mouse(2))))
        XCTAssertTrue(gate.release(.r2))
    }
}
