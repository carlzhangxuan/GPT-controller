import AppKit
import XCTest

@testable import SenseControl

final class MeetTargetTests: XCTestCase {
    typealias Focus = MeetControlFocus

    func testWindowChoiceNeverSearchesBehindTheSelection() throws {
        var mainLookups = 0
        func main() -> Int? {
            mainLookups += 1
            return 2
        }
        XCTAssertEqual(try ChromeMeet.selectedWindow(focused: 1, main: main(), minimized: { _ in false }), 1)
        XCTAssertThrowsError(try ChromeMeet.selectedWindow(focused: 1, main: main(), minimized: { $0 == 1 }))
        XCTAssertEqual(mainLookups, 0)
        XCTAssertEqual(try ChromeMeet.selectedWindow(focused: nil, main: main(), minimized: { _ in false }), 2)
        XCTAssertThrowsError(try ChromeMeet.selectedWindow(focused: nil, main: main(), minimized: { _ in true }))
        XCTAssertThrowsError(try ChromeMeet.selectedWindow(focused: Int?.none, main: nil, minimized: { _ in false }))
    }

    func testIdentityPinsBrowserWindowDocumentAndCompleteURL() {
        // Opaque handles only. No AX attributes, permissions or actual tabs.
        let first = AXUIElementCreateSystemWide()
        let second = AXUIElementCreateApplication(ProcessInfo.processInfo.processIdentifier)
        let room = "https://meet.google.com/abc-defg-hij?authuser=1"
        func tab(_ address: String, pid: pid_t = 55, otherWindow: Bool = false, otherDoc: Bool = false)
            -> MeetTabIdentity
        {
            MeetTabIdentity(pid: pid, window: otherWindow ? second : first,
                document: otherDoc ? first : second, url: URL(string: address)!)
        }
        let locked = tab(room)
        XCTAssertEqual(locked.code, "abc-defg-hij")
        XCTAssertTrue(locked.matches(nil))
        XCTAssertTrue(tab(room).matches(locked))
        for replacement in [
            tab(room, pid: 56), tab(room, otherWindow: true), tab(room, otherDoc: true),
            tab("https://meet.google.com/abc-defg-hij?authuser=2"),
            tab("https://meet.google.com/aaa-aaaa-aaa?authuser=1"), tab(room + "&pli=1")
        ] {
            XCTAssertFalse(replacement.matches(locked))
        }
        XCTAssertFalse(tab("https://example.com/abc-defg-hij").matches(nil))
        XCTAssertFalse(tab(room, pid: 0).matches(nil))
    }

    func testOnlyActiveChromeOrTheVisibleFrontmostSensePanelMayStart() {
        func focus(_ front: pid_t?, chrome: Bool = false, panel: Bool = false) -> Focus {
            Focus(frontmost: front, chrome: 1, chromeActive: chrome, sense: 2, panelVisible: panel)
        }
        XCTAssertEqual(focus(1, chrome: true), .chrome)
        XCTAssertEqual(focus(2, panel: true), .panel)
        for blocked in [focus(1), focus(2), focus(3, panel: true), focus(nil, chrome: true)] {
            XCTAssertEqual(blocked, .other)
            XCTAssertNil(blocked.route(from: .chrome, keyboardSafe: true))
            XCTAssertNil(blocked.route(from: .panel, keyboardSafe: false))
            XCTAssertNil(Focus.chrome.route(from: blocked, keyboardSafe: true))
        }
    }

    func testDeviceScanSkipsCaptionsAndChatButNotTheCallToolbar() {
        XCTAssertTrue(ChromeMeet.skipsRegion(role: "AXRegion", subrole: nil) { ["Captions"] })
        XCTAssertTrue(ChromeMeet.skipsRegion(role: "AXGroup", subrole: "AXLandmarkRegion") { ["字幕"] })
        XCTAssertTrue(ChromeMeet.skipsRegion(role: "AXScrollArea", subrole: "AXDocumentRegion") {
            ["Live  CAPTIONS"]
        })
        for subrole in ["AXApplicationLog", "AXLandmarkComplementary"] {
            XCTAssertTrue(ChromeMeet.skipsRegion(role: "AXGroup", subrole: subrole) { [] })
        }
        XCTAssertFalse(ChromeMeet.skipsRegion(role: "AXToolbar", subrole: nil) { ["Captions"] })
        XCTAssertFalse(ChromeMeet.skipsRegion(role: "AXGroup", subrole: "AXLandmarkRegion") { ["Call controls"] })
    }

    func testNoBackgroundKeysEvenWhenFocusMovesDuringAHold() {
        XCTAssertEqual(Focus.chrome.route(from: .chrome, keyboardSafe: true), .shortcut)
        XCTAssertEqual(Focus.chrome.route(from: .chrome, keyboardSafe: false), .press)
        for safe in [true, false] {
            for restoring in [true, false] {
                XCTAssertEqual(Focus.panel.route(from: .panel, keyboardSafe: safe, restoring: restoring), .press)
                XCTAssertEqual(Focus.panel.route(from: .chrome, keyboardSafe: safe, restoring: restoring), .press)
                XCTAssertEqual(Focus.chrome.route(from: .panel, keyboardSafe: safe, restoring: restoring), .press)
            }
            XCTAssertNil(Focus.other.route(from: .chrome, keyboardSafe: safe))
            XCTAssertEqual(Focus.other.route(from: .chrome, keyboardSafe: safe, restoring: true), .press)
            XCTAssertEqual(Focus.other.route(from: .panel, keyboardSafe: safe, restoring: true), .press)
        }
    }
}
