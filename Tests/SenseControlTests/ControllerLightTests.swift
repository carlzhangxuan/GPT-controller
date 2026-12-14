import XCTest

@testable import ControllerCore
@testable import SenseControl

final class ControllerLightTests: XCTestCase {
    typealias RGB = LightBarOutput.RGB
    private final class Device {
        var value: RGB
        var writes: [RGB] = []
        var reads = 0
        init(_ value: RGB) { self.value = value }
        lazy var output = LightBarOutput(read: { [unowned self] in
            reads += 1
            return value
        }, write: { [unowned self] color in
            value = color
            writes.append(color)
        })
    }
    private let original = RGB(0.5, 0.12, 0.02)
    private var now: TimeInterval = 10
    private lazy var device = Device(original)
    private lazy var bar = ControllerLight(defaults: nil, automatic: false, clock: { [unowned self] in now })

    private func update(_ signal: LightSignal = .idle, _ profile: ApplicationProfile = .chatGPT,
                        enabled: Bool = true) {
        bar.update(output: device.output, connected: true, enabled: enabled, profile: profile, signal: signal)
    }
    override func tearDown() {
        bar.stop()
        super.tearDown()
    }

    func testWritesAreBoundedAndSystemRestoresExactColorOnlyOnce() {
        device.output.apply(nil)
        XCTAssertTrue(device.writes.isEmpty)
        device.output.apply(RGB(2, 0.61, -2))
        device.output.apply(RGB(1, 0.61, 0))
        device.output.apply(RGB(.nan, 1, 0))
        XCTAssertEqual(device.writes, [RGB(1, 0.61, 0)])
        device.output.apply(nil)
        device.output.apply(nil)
        XCTAssertEqual(device.reads, 1)
        XCTAssertEqual(device.writes, [RGB(1, 0.61, 0), original])
    }

    func testStatesFollowDictationAndOnlyConfirmedMeetMic() {
        for app in [ApplicationProfile.chatGPT, .voiceInput] {
            XCTAssertEqual(LightSignal.resolve(profile: app, phase: .idle, microphoneOn: false), .idle)
            XCTAssertEqual(LightSignal.resolve(profile: app, phase: .listening, microphoneOn: nil), .listening)
            for phase in [VoicePhase.opening, .finishing] {
                XCTAssertEqual(LightSignal.resolve(profile: app, phase: phase, microphoneOn: nil), .finishing)
            }
        }
        XCTAssertEqual(LightSignal.resolve(profile: .googleMeet, phase: .idle, microphoneOn: nil), .idle)
        XCTAssertEqual(LightSignal.resolve(profile: .googleMeet, phase: .idle, microphoneOn: false), .muted)
        XCTAssertEqual(LightSignal.resolve(profile: .googleMeet, phase: .idle, microphoneOn: true), .live)
        XCTAssertEqual(LightSignal.live.rgb, LightSignal.listening.rgb)
    }

    func testPauseProfileChangeAndExitGiveBackOriginalColor() {
        update()
        update()
        XCTAssertEqual(device.writes, [LightSignal.idle.rgb * 0.8])
        update(.listening)
        XCTAssertEqual(device.value, LightSignal.listening.rgb * 0.8)
        update(.muted, .googleMeet)
        XCTAssertEqual(Array(device.writes.suffix(2)), [original, LightSignal.muted.rgb * 0.8])
        update(.idle, .googleMeet, enabled: false)
        XCTAssertEqual(device.value, original)
        XCTAssertEqual(bar.availability, .paused)
        bar.toggleTest()
        XCTAssertFalse(bar.testing)
        let system = RGB(0.5, 0.6, 0.1)
        device.value = system
        update()
        bar.stop()
        XCTAssertEqual(device.value, system)
    }

    func testReattachRestoresEachPadAndNeverWritesToUnsupportedDevice() {
        let next = Device(RGB(0.01, 0.15, 0.3))
        let nextOriginal = next.value
        update()
        bar.update(output: next.output, connected: true, enabled: true, profile: .chatGPT, signal: .idle)
        XCTAssertEqual(device.value, original)
        XCTAssertEqual(next.value, LightSignal.idle.rgb * 0.8)
        bar.update(output: nil, connected: false, enabled: true, profile: .chatGPT, signal: .idle)
        XCTAssertEqual(next.value, nextOriginal)
        XCTAssertEqual(bar.availability, .disconnected)
        bar.update(output: nil, connected: true, enabled: true, profile: .chatGPT, signal: .idle)
        XCTAssertEqual(bar.availability, .unsupported)
        bar.toggleTest()
        XCTAssertFalse(bar.testing)
        XCTAssertNil(bar.color)
    }

    func testDemoStopsOnActivityAndCannotMaskMicState() {
        update()
        bar.toggleTest()
        XCTAssertTrue(bar.testing)
        now += 1
        bar.render()
        XCTAssertNotEqual(bar.color, LightSignal.idle.rgb * 0.8)
        update(.listening)
        XCTAssertFalse(bar.testing)
        XCTAssertEqual(device.value, LightSignal.listening.rgb * 0.8)
        update(.live, .googleMeet)
        bar.toggleTest()
        XCTAssertFalse(bar.testing)
        update(.muted, .googleMeet)
        XCTAssertEqual(device.value, LightSignal.muted.rgb * 0.8)
        XCTAssertFalse(bar.canTest)
    }

    func testDemoDurationAndSystemMode() {
        bar.mode = .system
        update()
        XCTAssertTrue(device.writes.isEmpty)
        bar.toggleTest()
        for (offset, signal) in [LightSignal.listening, .finishing, .muted, .idle].enumerated() {
            now = 14 + Double(offset)
            bar.render()
            XCTAssertTrue(bar.testing)
            XCTAssertEqual(device.value, signal.rgb * 0.8)
        }
        now = 18
        bar.render()
        XCTAssertFalse(bar.testing)
        XCTAssertEqual(device.value, original)
        update(.listening)
        XCTAssertEqual(device.value, original)
    }

    func testRainbowCyclesOnceInTwelveSecondsAndYieldsToSpeech() {
        bar.mode = .rainbow
        update()
        let start = device.value
        now += 4
        bar.render()
        XCTAssertNotEqual(start, device.value)
        now += 8
        bar.render()
        XCTAssertEqual(start, device.value)
        update(.listening)
        let count = device.writes.count
        now += 3
        bar.render()
        XCTAssertEqual(device.writes.count, count)
        XCTAssertEqual(device.value, LightSignal.listening.rgb * 0.8)
        bar.brightness = 0.45
        XCTAssertEqual(device.value, LightSignal.listening.rgb * 0.45)
        bar.mode = .system
        XCTAssertEqual(device.value, original)
    }

    func testChoicesPersistWithoutChangingControllerMappings() throws {
        let suite = "LightBarTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let first = ControllerLight(defaults: defaults)
        XCTAssertEqual(first.mode, .status)
        first.mode = .rainbow
        first.brightness = 0.55
        let next = ControllerLight(defaults: defaults)
        XCTAssertEqual(next.mode, .rainbow)
        XCTAssertEqual(next.brightness, 0.55)
        XCTAssertNil(defaults.object(forKey: Preferences.storeKey))
    }
}
