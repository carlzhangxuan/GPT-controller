import Speech
import XCTest

@testable import SenseControl

final class LocalSpeechTests: XCTestCase {
    private final class Stream: SpeechStream {
        var uid: String?
        var locale: Locale?
        var send: ((LocalSpeechEvent) -> Void)?
        var stops = 0

        func start(uid: String, locale: Locale, report: @escaping (LocalSpeechEvent) -> Void) {
            self.uid = uid
            self.locale = locale
            send = report
        }
        func stop() { stops += 1 }
    }

    private let mic = MacInput(uid: "usb-1", name: "Test input")
    private let language = Locale(identifier: "zh-CN")
    private var failures: [String] = []
    private var updates: [MeetCaption] = []
    private var ready = 0

    private func start(_ input: LocalSpeech) {
        input.start(
            locale: language, onReady: { self.ready += 1 },
            onUpdate: { self.updates.append($0) }, onFailure: { self.failures.append($0) })
    }

    func testRequestsRequireOnDeviceRecognitionAndReportCorrections() {
        let request = LocalSpeech.request()
        XCTAssertTrue(request.requiresOnDeviceRecognition)
        XCTAssertTrue(request.shouldReportPartialResults)
        XCTAssertTrue(request.addsPunctuation)
        XCTAssertFalse(request === LocalSpeech.request())
    }

    func testPermissionsAreLazyAndDeniedAccessNeverOpensInput() {
        var device: MacInput?
        var allowSpeech = false
        var prompts = [String]()
        let input = LocalSpeech(
            route: { device },
            speechAccess: { prompts.append("speech"); $0(allowSpeech) },
            micAccess: { prompts.append("mic"); $0(false) },
            makeStream: { XCTFail("Unexpected capture"); return Stream() })
        XCTAssertTrue(prompts.isEmpty)
        start(input)
        XCTAssertTrue(prompts.isEmpty)
        device = mic
        start(input)
        XCTAssertEqual(prompts, ["speech"])
        allowSpeech = true
        start(input)
        XCTAssertEqual(prompts, ["speech", "speech", "mic"])
        XCTAssertEqual(failures.count, 3)
        XCTAssertEqual(ready, 0)
    }

    func testLatePermissionCallbacksAndChangedRouteCannotStartCapture() {
        var device = mic
        var speech: ((Bool) -> Void)?
        var microphone: ((Bool) -> Void)?
        let input = LocalSpeech(
            route: { device }, speechAccess: { speech = $0 }, micAccess: { microphone = $0 },
            makeStream: { XCTFail("Unexpected capture"); return Stream() })
        start(input)
        input.stop()
        speech?(true)
        XCTAssertNil(microphone)
        start(input)
        speech?(true)
        input.stop()
        microphone?(true)
        XCTAssertTrue(failures.isEmpty)
        start(input)
        speech?(true)
        device = MacInput(uid: "usb-2", name: mic.name)
        microphone?(true)
        XCTAssertEqual(failures.count, 1)
        XCTAssertEqual(ready, 0)
    }

    func testStreamUsesSelectedLocaleAndDropsLateEventsAfterStopOrFailure() {
        let stream = Stream()
        let input = LocalSpeech(
            route: { self.mic }, speechAccess: { $0(true) }, micAccess: { $0(true) },
            makeStream: { stream })
        start(input)
        XCTAssertEqual(stream.uid, mic.uid)
        XCTAssertEqual(stream.locale, language)
        XCTAssertEqual(ready, 0)
        let old = stream.send
        old?(.ready)
        let caption = MeetCaption(id: "1", speaker: "Mac input", text: "First")
        old?(.caption(caption))
        input.stop()
        input.stop()
        XCTAssertEqual(stream.stops, 1)
        start(input)
        old?(.ready)
        old?(.caption(caption))
        old?(.failed("Old failure"))
        stream.send?(.failed("Device lost"))
        stream.send?(.caption(caption))
        XCTAssertEqual(ready, 1)
        XCTAssertEqual(updates, [caption])
        XCTAssertEqual(failures, ["Device lost"])
        XCTAssertEqual(stream.stops, 2)
    }

    func testOnlySilenceIsRecoverable() {
        XCTAssertNil(LocalSpeech.failure(for: NSError(domain: "kAFAssistantErrorDomain", code: 1110)))
        XCTAssertNotNil(LocalSpeech.failure(for: NSError(domain: "other", code: 1110)))
        XCTAssertNotNil(LocalSpeech.failure(for: NSError(domain: "kLSRErrorDomain", code: 102)))
        XCTAssertNotNil(LocalSpeech.failure(for: NSError(domain: "kAFAssistantErrorDomain", code: 1700)))
    }
}
