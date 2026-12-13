import AppKit
import XCTest
@testable import SenseControl

final class MeetLinkTests: XCTestCase {
    private func tab(_ code: String = "abc-defg-hij") -> MeetTabIdentity {
        MeetTabIdentity(pid: 17, window: AXUIElementCreateSystemWide(),
            document: AXUIElementCreateApplication(ProcessInfo.processInfo.processIdentifier),
            url: URL(string: "https://meet.google.com/\(code)?authuser=2")!)
    }

    func testCaptureNeedsReadyCallAndStopsBeingAvailableOnMissingTab() {
        let target = tab()
        var link = MeetLink()
        XCTAssertNil(link.captureTarget)
        for stage in [MeetReadiness.Stage.preview, .captionsOff, .unavailable, .ready] {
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
