import AppKit
import XCTest
@testable import SenseControl

final class MeetLinkTests: XCTestCase {
    private func tab(_ code: String = "abc-defg-hij") -> MeetTabIdentity {
        MeetTabIdentity(pid: 17, window: AXUIElementCreateSystemWide(),
            document: AXUIElementCreateApplication(ProcessInfo.processInfo.processIdentifier),
            url: URL(string: "https://meet.google.com/\(code)?authuser=2")!)
    }

    func testMicBadgeDoesNotInferTransmissionFromPreviewOrAChangedTab() {
        let original = tab()
        var link = MeetLink()
        XCTAssertEqual(link.micLabel, "Meet mic unverified")
        link.received(.init(identity: original, stage: .preview, microphoneOn: true))
        XCTAssertEqual(link.micLabel, "Meet preview · Not in call")
        link.received(.init(identity: original, stage: .captionsOff, microphoneOn: true))
        XCTAssertEqual(link.micLabel, "Meet mic on")
        link.received(.init(identity: original, stage: .ready, microphoneOn: false))
        XCTAssertEqual(link.micLabel, "Meet muted")
        link.received(.init(identity: original, stage: .captionsUnknown))
        XCTAssertEqual(link.micLabel, "Meet mic unverified")
        link.received(.init(identity: tab("qqq-wwww-eee"), stage: .ready, microphoneOn: true))
        XCTAssertEqual(link.micLabel, "Meet mic unverified")
    }

    func testCaptureNeedsReadyCallAndStopsBeingAvailableOnMissingTab() {
        let target = tab()
        var link = MeetLink()
        XCTAssertNil(link.captureTarget)
        for stage in [MeetReadiness.Stage.preview, .captionsOff, .captionsUnknown, .unavailable, .ready] {
            link.received(.init(identity: target, stage: stage))
            XCTAssertEqual(link.captureTarget != nil, stage == .ready)
            XCTAssertTrue(link.title.contains(target.code))
            XCTAssertFalse(link.title.contains("authuser"))
        }
        link.lost("Browser closed.")
        XCTAssertNil(link.captureTarget)
        XCTAssertEqual(link.guidance, "Browser closed.")
        XCTAssertEqual(link.bound, target)
    }

    func testCallIdentificationAndCaptionReadinessAreSeparateSteps() {
        var link = MeetLink()
        let target = tab()
        link.received(.init(identity: target, stage: .unavailable))
        XCTAssertTrue(link.guidance.contains("Leave"))
        XCTAssertFalse(link.title.contains("In call"))
        link.received(.init(identity: target, stage: .captionsUnknown))
        XCTAssertTrue(link.title.contains("In call"))
        XCTAssertTrue(link.guidance.contains("verify CC"))
        XCTAssertNil(link.captureTarget)
        link.received(.init(identity: target, stage: .captionsOff))
        XCTAssertTrue(link.guidance.contains("Turn on captions"))
        XCTAssertNil(link.captureTarget)
        link.received(.init(identity: target, stage: .ready))
        XCTAssertEqual(link.captureTarget, target)
        XCTAssertTrue(link.guidance.contains("Captions on"))
    }

    func testReplacementNeedsConfirmationAndRejectsAStaleChoice() {
        var link = MeetLink()
        let original = tab(), second = tab("bbb-bbbb-bbb"), third = tab("ccc-cccc-ccc")
        link.received(.init(identity: original, stage: .preview))
        link.received(.init(identity: second, stage: .ready))
        XCTAssertTrue(link.changed)
        XCTAssertNil(link.captureTarget)
        link.received(.init(identity: third, stage: .ready))
        XCTAssertFalse(link.useSelected(second))
        XCTAssertEqual(link.bound, original)
        XCTAssertTrue(link.useSelected(third))
        XCTAssertEqual(link.captureTarget, third)
        XCTAssertFalse(link.changed)
    }

    func testRecoveringFromWrongWindowClearsStaleCheckWithoutLosingDeviceWarnings() {
        var prefs = Preferences()
        prefs.application = .googleMeet
        let service = Service(preferences: prefs, save: { _ in })
        let ready = MeetReadiness(identity: tab(), stage: .ready)
        service.applyMeetProbe(.success(ready))
        service.applyMeetProbe(.failure(ChromeMeet.Failure.window))
        service.showTabNotice(ChromeMeet.Failure.changed.localizedDescription)
        XCTAssertFalse(service.status.isEmpty)
        service.applyMeetProbe(.success(ready))
        XCTAssertEqual(service.status, "")
        service.showTabNotice("In call")
        service.status = "Check your microphone in Meet."
        service.applyMeetProbe(.failure(ChromeMeet.Failure.changed))
        XCTAssertEqual(service.status, "Check your microphone in Meet.")
    }

    func testClosingPanelWithHotkeysRetainsOnlyTheRoomAndRequiresFreshVerification() {
        var prefs = Preferences()
        prefs.application = .googleMeet
        prefs.assign(.meetMic, to: .mouse(3))
        let service = Service(preferences: prefs, save: { _ in })
        let original = tab()
        service.applyMeetProbe(.success(.init(identity: original, stage: .ready)))
        service.suspendPanel()
        XCTAssertEqual(service.meetLink.bound, original)
        XCTAssertNil(service.meetLink.current)
        XCTAssertNil(service.meetLink.captureTarget)
        let other = tab("bbb-bbbb-bbb")
        service.applyMeetProbe(.success(.init(identity: other, stage: .ready)))
        XCTAssertTrue(service.meetLink.changed)
        XCTAssertNil(service.meetLink.captureTarget)
        service.useMeetTab(other)
        XCTAssertEqual(service.meetLink.bound, other)
        service.prefs.enabled = false
        XCTAssertNil(service.meetLink.bound)
    }

    func testChangingProfileOrSuspendingPanelReleasesTheBoundRoom() {
        var prefs = Preferences()
        prefs.application = .googleMeet
        let service = Service(preferences: prefs, save: { _ in })
        let ready = MeetReadiness(identity: tab(), stage: .ready)
        service.applyMeetProbe(.success(ready))
        XCTAssertEqual(service.meetLink.captureTarget, ready.identity)
        service.suspendPanel()
        XCTAssertNil(service.meetLink.bound)
        service.applyMeetProbe(.success(ready))
        service.prefs.enabled = false
        service.applyMeetProbe(.success(ready))
        XCTAssertNil(service.meetLink.bound)
        service.prefs.enabled = true
        service.applyMeetProbe(.success(ready))
        service.prefs.application = .chatGPT
        XCTAssertNil(service.meetLink.bound)
    }
}
