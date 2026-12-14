import XCTest
@testable import SenseControl

final class SoundSelectionTests: XCTestCase {
    private let mic = InputDevice(id: 1, uid: "mic", name: "Desk mic")
    private let speaker = OutputDevice(id: 2, uid: "speaker", name: "Speakers")
    private let padMic = InputDevice(id: 3, uid: "pad-in", name: "DualSense Wireless Controller", isController: true)
    private let jack = OutputDevice(id: 4, uid: "pad-out", name: "DualSense Wireless Controller", isController: true)

    func testFollowsDefaultUntilPreviewAndResumesWhenDefaultChosen() {
        let other = InputDevice(id: 5, uid: "other", name: "Webcam")
        let devices = [mic, other, padMic]
        var inputs = SoundSelection<InputPort>()
        inputs.update(devices: devices, defaultID: mic.id) { _ in nil }
        XCTAssertEqual(inputs.selected, mic)
        inputs.update(devices: devices, defaultID: other.id) { _ in nil }
        XCTAssertEqual(inputs.selected, other)

        inputs.choose(padMic.id) { _ in nil }
        XCTAssertEqual(inputs.system, other)
        inputs.update(devices: devices.reversed(), defaultID: mic.id) { _ in nil }
        XCTAssertEqual(inputs.system, mic)
        XCTAssertEqual(inputs.selected, padMic)

        inputs.choose(mic.id) { _ in nil }
        inputs.update(devices: devices, defaultID: other.id) { _ in nil }
        XCTAssertEqual(inputs.selected, other)
    }

    func testUnplugAndReusedIDNeverRedirectPreviewOrReadAnotherOutput() {
        var outputs = SoundSelection<OutputPort>()
        outputs.update(devices: [speaker, jack], defaultID: speaker.id) { _ in nil }
        outputs.choose(jack.id) { _ in
            OutputDevice.State(volume: 0.4, canSetVolume: true, muted: false, canMute: true, format: "Stereo")
        }
        XCTAssertNotNil(outputs.levels)
        let replacement = OutputDevice(id: jack.id, uid: "other", name: jack.name, isController: true)
        for devices in [[speaker], [speaker, replacement]] {
            outputs.update(devices: devices, defaultID: speaker.id) { _ in
                XCTFail("A missing selection cannot supply levels")
                return nil
            }
            XCTAssertTrue(outputs.missing)
            XCTAssertNil(outputs.selected)
            XCTAssertNil(outputs.levels)
            XCTAssertEqual(outputs.system, speaker)
        }
        XCTAssertFalse(OutputDevice.Change.volume(0.3).accepts(jack, selected: jack, liveUID: replacement.uid))
        outputs.choose(speaker.id) { _ in nil }
        XCTAssertFalse(outputs.missing)
        XCTAssertEqual(outputs.selected, speaker)
    }

    func testIdenticallyNamedControllerEndpointsHaveIndependentPreviews() {
        var inputs = SoundSelection<InputPort>()
        var outputs = SoundSelection<OutputPort>()
        inputs.update(devices: [mic, padMic], defaultID: mic.id) { _ in nil }
        outputs.update(devices: [speaker, jack], defaultID: speaker.id) { _ in nil }
        inputs.choose(padMic.id) { _ in nil }
        XCTAssertEqual(outputs.selected, speaker)
        outputs.choose(jack.id) { _ in nil }
        XCTAssertEqual(inputs.selected?.displayName, "DualSense · USB microphone")
        XCTAssertEqual(outputs.selected?.displayName, "DualSense · USB headphones")
        XCTAssertEqual(inputs.system, mic)
        XCTAssertEqual(outputs.system, speaker)
        XCTAssertEqual(speaker.displayName, speaker.name)
        inputs.update(devices: [mic], defaultID: mic.id) { _ in nil }
        XCTAssertTrue(inputs.missing)
        XCTAssertEqual(outputs.selected, jack)
    }

    func testOutputOnlyEnablesSpeakerAndRetainsSoundTestsOutsideAppleMusic() {
        let snapshot = InputSnapshot(audioOutputName: jack.name)
        for profile in [ApplicationProfile.chatGPT, .googleMeet, .voiceInput] {
            XCTAssertEqual(profile.availableInputs(in: snapshot, controller: false, microphone: false),
                [.microphone, .speaker])
        }
        XCTAssertEqual(ApplicationProfile.appleMusic.availableInputs(
            in: snapshot, controller: false, microphone: false), [.speaker])
        XCTAssertTrue(InputSnapshot().available(controller: false, microphone: false).isEmpty)
    }

    func testMicrophoneAloneDoesNotEnableSpeaker() {
        let snapshot = InputSnapshot()
        XCTAssertEqual(snapshot.available(controller: false, microphone: true), [.microphone])
        XCTAssertTrue(ApplicationProfile.appleMusic.availableInputs(
            in: snapshot, controller: false, microphone: true).isEmpty)
    }

    private final class Player: TonePlayer {
        var targets: [OutputDevice] = []
        var callbacks: [(Bool) -> Void] = []
        var stops = 0

        func start(_ device: OutputDevice, completion: @escaping (Bool) -> Void) {
            targets.append(device)
            callbacks.append(completion)
        }

        func stop() { stops += 1 }
    }

    @MainActor
    func testHidingPanelOrChangingProfileStopsPlayback() {
        let player = Player()
        let check = OutputCheck(player: player)
        let service = Service(microphone: MicrophoneCheck(route: { nil }), outputCheck: check,
            preferences: Preferences(), save: { _ in })
        check.start(jack)
        service.suspendPanel()
        XCTAssertEqual(check.state, .idle)
        check.start(jack)
        service.prefs.application = .appleMusic
        player.callbacks[1](true)
        XCTAssertEqual(check.state, .idle)
        XCTAssertEqual(player.stops, 2)
    }

    func testOutputCheckIgnoresDuplicatesAndLateCallbacksAfterStopOrRestart() {
        let player = Player()
        let check = OutputCheck(player: player)
        check.start(jack)
        check.start(speaker)
        XCTAssertEqual(player.targets, [jack])
        XCTAssertTrue(check.running)
        check.cancel()
        check.cancel()
        XCTAssertEqual(player.stops, 1)
        player.callbacks[0](true)
        XCTAssertEqual(check.state, .idle)

        check.start(speaker)
        XCTAssertEqual(player.targets, [jack, speaker])
        player.callbacks[0](false)
        XCTAssertEqual(check.state, .playing)
        player.callbacks[1](true)
        XCTAssertEqual(check.state, .sent)
        check.start(jack)
        player.callbacks[2](false)
        XCTAssertEqual(check.state, .failed)
        XCTAssertFalse(check.running)
    }
}
