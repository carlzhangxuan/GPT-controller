import Speech
import XCTest

@testable import SenseControl

final class LocalSpeechTests: XCTestCase {
    private final class Stream: SpeechStream {
        var uid: String?
        var locale: Locale?
        var send: ((LocalSpeechEvent) -> Void)?
        var finishHandler: (() -> Void)?
        var finishes = 0
        var stops = 0

        func start(uid: String, locale: Locale, report: @escaping (LocalSpeechEvent) -> Void) {
            self.uid = uid
            self.locale = locale
            send = report
        }
        func finish(_ completion: @escaping () -> Void) {
            finishes += 1
            finishHandler = completion
        }
        func stop() { stops += 1 }
    }

    private let mic = MacInput(uid: "usb-1", name: "Test input")
    private let language = Locale(identifier: "zh-CN")
    private var failures: [String] = []
    private var updates: [MeetCaption] = []
    private var ready = 0

    private func start(_ input: LocalSpeech, voiceInput: Bool = false) {
        input.start(
            locale: language, voiceInput: voiceInput, onReady: { self.ready += 1 },
            onUpdate: { self.updates.append($0) }, onFailure: { self.failures.append($0) })
    }

    func testRequestsRequireOnDeviceRecognitionAndReportCorrections() {
        let request = LocalSpeech.request()
        XCTAssertTrue(request.requiresOnDeviceRecognition)
        XCTAssertTrue(request.shouldReportPartialResults)
        XCTAssertTrue(request.addsPunctuation)
        XCTAssertFalse(request === LocalSpeech.request())
    }

    func testVoiceInputKeepsRecognitionLocalAndDisablesAutomaticPunctuation() {
        let request = LocalSpeech.request(voiceInput: true)
        XCTAssertTrue(request.requiresOnDeviceRecognition)
        XCTAssertTrue(request.shouldReportPartialResults)
        XCTAssertFalse(request.addsPunctuation)
        XCTAssertTrue(LocalSpeech.request().addsPunctuation)
        let failure = LocalSpeech.failure(for: NSError(domain: "other", code: 1), voiceInput: true)
        XCTAssertFalse(failure?.contains("Meet") ?? true)
    }

    private func voiceInput(_ stream: Stream, timeout: TimeInterval = 5) -> LocalSpeech {
        let input = LocalSpeech(
            route: { self.mic }, speechAccess: { $0(true) }, micAccess: { $0(true) },
            finishTimeout: timeout, makeStream: { stream })
        start(input, voiceInput: true)
        return input
    }

    func testFinishWaitsForCorrectionsAndBufferedTailExactlyOnce() {
        let stream = Stream()
        let input = voiceInput(stream)
        var completions = 0
        stream.send?(.ready)
        stream.send?(.caption(MeetCaption(id: "first", speaker: "Mac input", text: "git star")))
        input.finish {
            completions += 1
            XCTAssertEqual(self.updates.map(\.text), ["git star", "git status", "今天"])
            XCTAssertEqual(self.updates.map(\.id), ["first", "first", "tail"])
        }
        input.finish { XCTFail("Repeated release committed twice") }
        XCTAssertEqual(stream.finishes, 1)
        XCTAssertEqual(stream.stops, 0)
        XCTAssertEqual(completions, 0)
        stream.send?(.caption(MeetCaption(id: "first", speaker: "Mac input", text: "git status")))
        stream.send?(.caption(MeetCaption(id: "tail", speaker: "Mac input", text: "今天")))
        stream.finishHandler?()
        stream.finishHandler?()
        stream.send?(.caption(MeetCaption(id: "late", speaker: "Mac input", text: "Late")))
        input.finish { XCTFail("Idle release committed twice") }
        XCTAssertEqual(completions, 1)
        XCTAssertEqual(updates.count, 3)
        XCTAssertEqual(stream.stops, 1)
    }

    func testReleaseDuringAuthorizationCannotOpenTheMicrophone() {
        var permission: ((Bool) -> Void)?
        let input = LocalSpeech(
            route: { self.mic }, speechAccess: { permission = $0 },
            micAccess: { _ in XCTFail("Asked for microphone after release") },
            makeStream: { XCTFail("Capture started after release"); return Stream() })
        start(input, voiceInput: true)
        var completions = 0
        input.finish { completions += 1 }
        permission?(true)
        XCTAssertEqual(completions, 1)
        XCTAssertTrue(updates.isEmpty)
    }

    func testCancelRestartAndFailureInvalidatePendingFinalization() {
        let stream = Stream()
        let input = voiceInput(stream)
        input.finish { XCTFail("Canceled session committed") }
        let canceled = stream.finishHandler
        input.stop()
        canceled?()
        start(input, voiceInput: true)
        input.finish { XCTFail("Previous session committed") }
        let replaced = stream.finishHandler
        start(input, voiceInput: true)
        input.finish { XCTFail("Failed session committed") }
        replaced?()
        stream.send?(.ready)
        XCTAssertEqual(ready, 0)
        stream.send?(.failed("Device lost"))
        stream.finishHandler?()
        XCTAssertEqual(failures, ["Device lost"])
        XCTAssertEqual(stream.stops, 3)
    }

    func testFinishTimeoutUsesLatestPartialAndRejectsLateResults() {
        let stream = Stream()
        let input = voiceInput(stream, timeout: 0)
        let done = expectation(description: "Recognition stopped")
        let partial = MeetCaption(id: "1", speaker: "Mac input", text: "日本語")
        stream.send?(.caption(partial))
        input.finish { done.fulfill() }
        wait(for: [done], timeout: 1)
        stream.finishHandler?()
        stream.send?(.caption(MeetCaption(id: "1", speaker: "Mac input", text: "Late")))
        XCTAssertEqual(updates, [partial])
        XCTAssertEqual(stream.stops, 1)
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
