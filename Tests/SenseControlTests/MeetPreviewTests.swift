import XCTest

@testable import SenseControl

final class MeetPreviewTests: XCTestCase {
    typealias Page = MeetPreview<Int>
    let mic = Page.Button(node: 1, kind: .micOn)
    let camera = Page.Button(node: 2, kind: .cameraOff)
    let join = Page.Button(node: 3, kind: .join)
    let room = "https://meet.google.com/abc-defg-hij?authuser=1"
    func page(_ buttons: [Page.Button], url: String? = nil, document: Int = 10) -> Page? {
        Page(document: document, url: URL(string: url ?? room)!, buttons: buttons)
    }

    func testOnlySecureMeetRoomUrlsQualify() {
        let controls = [mic, camera, join]
        XCTAssertNotNil(page(controls))
        for url in [
            "http://meet.google.com/abc-defg-hij", "https://meet.google.com.example.org/abc-defg-hij",
            "https://meet.google.com@example.org/abc-defg-hij", "https://user@meet.google.com/abc-defg-hij",
            "https://meet.google.com:8443/abc-defg-hij", "https://meet.google.com/",
            "https://meet.google.com/landing", "https://meet.google.com/abc-defg-hij/other",
            "https://example.org/?url=https://meet.google.com/abc-defg-hij",
        ] {
            XCTAssertNil(page(controls, url: url), url)
        }
    }

    func testNoHomepageInCallOrConflictingJoinTargets() {
        let leave = Page.Button(node: 4, kind: .inCall)
        XCTAssertNil(page([join]))
        XCTAssertNil(page([mic, camera]))
        XCTAssertNil(page([mic, camera, leave]))
        XCTAssertNil(page([mic, camera, join, leave]))
        XCTAssertNil(page([mic, join, .init(node: 5, kind: .request)]))
    }

    func testTogglesAndJoinUseExactControls() throws {
        let ask = Page.Button(node: 6, kind: .request)
        for target in [join, ask] {
            let preview = try XCTUnwrap(page([mic, camera, target]))
            XCTAssertEqual(preview.plan(.meetJoin), .press(target))
            XCTAssertEqual(preview.plan(.meetMic), .press(mic))
            XCTAssertEqual(preview.plan(.meetCamera), .press(camera))
            guard case .blocked = preview.plan(.send) else { return XCTFail("Unexpected ChatGPT action") }
        }
    }

    func testCheckMicUsesMeetControlsWithoutJoiningOrChangingMuteState() throws {
        let test = Page.Button(node: 4, kind: .check)
        let menu = Page.Button(node: 5, kind: .audio)
        let muted = Page.Button(node: 6, kind: .micOff)
        XCTAssertEqual(try XCTUnwrap(page([mic, join, test, menu])).plan(.meetCheck), .press(test))
        XCTAssertEqual(try XCTUnwrap(page([mic, join, menu])).plan(.meetCheck), .press(menu))
        XCTAssertEqual(try XCTUnwrap(page([mic, join])).plan(.meetCheck), .showMeter(mic))
        guard case .blocked = try XCTUnwrap(page([muted, join])).plan(.meetCheck)
        else { return XCTFail("Checking must not unmute the device") }
    }

    func testDisabledAndAmbiguousControlsDoNothing() throws {
        var disabled = join
        disabled.enabled = false
        let preview = try XCTUnwrap(page([mic, .init(node: 7, kind: .micOff), disabled]))
        for action in [PadAction.meetMic, .meetJoin, .meetCamera, .meetCheck] {
            guard case .blocked = preview.plan(action) else { return XCTFail(action.name) }
        }
    }

    func testHeldJoinCannotMoveToAnotherTabRoomOrButton() throws {
        let original = try XCTUnwrap(page([mic, join]))
        XCTAssertTrue(original.stillTargets(original, action: .meetJoin))
        for next in [
            page([mic, join], document: 11),
            page([mic, join], url: "https://meet.google.com/zzz-zzzz-zzz"),
            page([mic, .init(node: 23, kind: .join)]),
            page([mic, .init(node: 3, kind: .request)]),
            page([.init(node: 1, kind: .micOff), join]),
            page([mic, camera, join]),
        ] {
            XCTAssertFalse(original.stillTargets(try XCTUnwrap(next), action: .meetJoin))
        }
    }

    func testExactButtonNamesAndShortcutHints() {
        XCTAssertEqual(MeetControl.identify("Turn on microphone (⌘ + d)"), .micOff)
        XCTAssertEqual(MeetControl.identify("Turn off camera (⌘E)"), .cameraOn)
        XCTAssertEqual(MeetControl.identify("Mute microphone"), .micOn)
        XCTAssertEqual(MeetControl.identify("Test microphone"), .check)
        XCTAssertEqual(MeetControl.identify("Join now"), .join)
        XCTAssertEqual(MeetControl.identify("Ask to join"), .request)
        XCTAssertEqual(MeetControl.identify("今すぐ参加"), .join)
        XCTAssertEqual(MeetControl.identify("关闭摄像头"), .cameraOn)
        for other in [
            "Join", "Join by phone", "Join now as a companion", "Test speakers", "Request access",
            "Turn off microphone for everyone", "Leave and join now",
        ] {
            XCTAssertNil(MeetControl.identify(other))
        }
    }
}
