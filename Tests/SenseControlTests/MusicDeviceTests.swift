import XCTest
@testable import SenseControl

final class MusicDeviceTests: XCTestCase {
    private let full = InputSnapshot(
        keyboards: [DesktopHID(id: "k", name: "Keyboard", transport: "USB", isReceiver: false)],
        mice: [DesktopHID(id: "m", name: "Mouse", transport: "USB", isReceiver: false)],
        cameras: [CameraChoice(id: "cam", name: "Camera")])

    func testMusicRailShowsOnlyThreeControlsEvenWithAllDevicesConnected() {
        let music = ApplicationProfile.appleMusic
        XCTAssertEqual(music.inputKinds, [.controller, .keyboard, .mouse])
        let available = music.availableInputs(in: full, controller: true, microphone: true)
        XCTAssertEqual(available, music.inputKinds)
        XCTAssertEqual(InputKind.selection(.microphone, in: available), .controller)
        XCTAssertEqual(InputKind.selection(.camera, in: available), .controller)
        XCTAssertEqual(InputKind.selection(.mouse, in: available), .mouse)
    }

    func testOnlyConnectedMusicControlsCanBecomeSelected() {
        var snapshot = full
        snapshot.keyboards = []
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
        for profile in [ApplicationProfile.chatGPT, .googleMeet, .voiceInput] {
            XCTAssertEqual(profile.inputKinds, InputKind.allCases)
            XCTAssertEqual(profile.availableInputs(in: full, controller: true, microphone: true), InputKind.allCases)
            XCTAssertEqual(profile.availableInputs(in: full, controller: false, microphone: false),
                [.keyboard, .mouse, .camera])
        }
    }
}
