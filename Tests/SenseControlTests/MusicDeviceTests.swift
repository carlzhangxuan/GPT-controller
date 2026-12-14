import XCTest
@testable import SenseControl

final class MusicDeviceTests: XCTestCase {
    private let full = InputSnapshot(
        keyboards: [DesktopHID(id: "k", name: "Keyboard", transport: "USB", isReceiver: false)],
        mice: [DesktopHID(id: "m", name: "Mouse", transport: "USB", isReceiver: false)],
        cameras: [CameraChoice(id: "cam", name: "Camera")], audioOutputName: "USB DAC")

    func testMusicRailIncludesSpeakerButOmitsMicrophoneAndCamera() {
        let music = ApplicationProfile.appleMusic
        XCTAssertEqual(music.inputKinds, [.controller, .keyboard, .mouse, .speaker])
        let available = music.availableInputs(in: full, controller: true, microphone: true)
        XCTAssertEqual(available, music.inputKinds)
        XCTAssertEqual(InputKind.selection(.microphone, in: available), .controller)
        XCTAssertEqual(InputKind.selection(.camera, in: available), .controller)
        XCTAssertEqual(InputKind.selection(.mouse, in: available), .mouse)
        XCTAssertEqual(InputKind.selection(.speaker, in: available), .speaker)
    }

    func testOnlyConnectedMusicControlsCanBecomeSelected() {
        var snapshot = full
        snapshot.keyboards = []
        snapshot.audioOutputName = nil
        let music = ApplicationProfile.appleMusic
        let available = music.availableInputs(in: snapshot, controller: false, microphone: true)
        XCTAssertEqual(available, [.mouse])
        XCTAssertEqual(InputKind.selection(.camera, in: available), .mouse)
        snapshot.mice = []
        let none = music.availableInputs(in: snapshot, controller: false, microphone: true)
        XCTAssertTrue(none.isEmpty)
        XCTAssertNil(InputKind.selection(.microphone, in: none))
    }

    func testOtherProfilesKeepTheirFullDeviceRail() {
        var withoutAudio = full
        withoutAudio.audioOutputName = nil
        for profile in [ApplicationProfile.chatGPT, .googleMeet, .voiceInput] {
            XCTAssertEqual(profile.inputKinds, InputKind.allCases)
            XCTAssertEqual(profile.availableInputs(in: full, controller: true, microphone: true), InputKind.allCases)
            XCTAssertEqual(profile.availableInputs(in: withoutAudio, controller: false, microphone: false),
                [.keyboard, .mouse, .camera])
        }
    }
}
