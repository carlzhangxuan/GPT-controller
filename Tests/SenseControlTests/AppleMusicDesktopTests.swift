import XCTest

@testable import SenseControl

final class AppleMusicDesktopTests: XCTestCase {
    private func music() -> Preferences {
        var prefs = Preferences()
        prefs.controlSelection = .appleMusic
        return prefs
    }

    private func plan(_ prefs: Preferences, keyboard: Bool = true, mouse: Bool = true) -> DesktopPlan {
        DesktopPlan(prefs: prefs, keymap: ChatKeymap(), keyboardPresent: keyboard, mousePresent: mouse)
    }

    private func target(_ prefs: Preferences, bundle: String? = "com.apple.Music", pid: pid_t = 17,
        secure: Bool = false, editable: Bool = false) -> DesktopTarget? {
        DesktopTarget.resolve(prefs: prefs, pid: pid, bundle: bundle, ownPID: 9, link: MeetLink(),
            secure: secure, editable: editable)
    }

    func testDefaultsUseOnlyTheMusicKeyboardAndMouseControls() {
        let prefs = music()
        let expected: [DesktopTrigger: PadAction] = [
            .key(49): .musicPlayPause, .key(123): .musicPrevious, .key(124): .musicNext,
            .key(126): .musicVolumeUp, .key(125): .musicVolumeDown,
            .mouse(2): .musicPlayPause, .mouse(3): .musicPrevious, .mouse(4): .musicNext,
        ]
        for (trigger, action) in expected {
            XCTAssertEqual(prefs.action(for: .desktop(trigger)), action)
        }
        XCTAssertEqual(plan(prefs).keys, [49, 123, 124, 125, 126])
        XCTAssertEqual(plan(prefs).mouse, [2, 3, 4])
        XCTAssertTrue(plan(prefs, keyboard: false).keys.isEmpty)
        XCTAssertTrue(plan(prefs, mouse: false).mouse.isEmpty)
        for button in [0, 1, 5, 6] { XCTAssertEqual(prefs.desktopAction(.mouse(button)), .none) }
        let bolt = DesktopHID(id: "usb:046d:c548:00000001:2", name: "MX Master 4", transport: "Logi Bolt", isReceiver: false)
        let routed = DesktopPlan(prefs: prefs, keymap: ChatKeymap(), keyboardPresent: false,
            mousePresent: true, mice: [bolt])
        XCTAssertEqual(routed.direct, [3, 4])
    }

    func testOnlyForegroundMusicOutsideTextAndSecureFieldsIsEligible() {
        var prefs = music()
        XCTAssertEqual(target(prefs), DesktopTarget(profile: .appleMusic, pid: 17, room: nil))
        XCTAssertNil(target(prefs, bundle: nil))
        XCTAssertNil(target(prefs, bundle: "com.apple.Music.extra"))
        XCTAssertNil(target(prefs, bundle: prefs.profile.primaryBundle))
        XCTAssertNil(target(prefs, pid: 9))
        XCTAssertNil(target(prefs, pid: 0))
        XCTAssertNil(target(prefs, secure: true))
        XCTAssertNil(target(prefs, editable: true))
        prefs.controlSelection = .off
        XCTAssertNil(target(prefs))
        XCTAssertTrue(plan(prefs).empty)
    }

    func testClearAllPersistsAndRestoreOnlyTouchesOnePeripheral() throws {
        var prefs = music()
        let defaults = plan(prefs)
        for code in defaults.keys { prefs.assign(.none, to: .key(code)) }
        for button in defaults.mouse { prefs.assign(.none, to: .mouse(button)) }
        prefs = try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(prefs))
        XCTAssertNil(target(prefs))
        XCTAssertTrue(plan(prefs).empty)
        prefs.restoreDesktop(mouse: true)
        XCTAssertEqual(plan(prefs).mouse, defaults.mouse)
        XCTAssertTrue(plan(prefs).keys.isEmpty)
        prefs.assign(.musicQueue, to: .mouse(3))
        prefs.assign(.musicStop, to: .key(0))
        prefs.restoreDesktop(mouse: false)
        XCTAssertEqual(plan(prefs).keys, defaults.keys)
        XCTAssertEqual(prefs.desktopAction(.mouse(3)), .musicQueue)
        prefs.restoreDesktop(mouse: true)
        XCTAssertEqual(plan(prefs), defaults)
        XCTAssertNil(prefs.musicDesktopBindings)
    }

    func testAssignmentsStayLocalAndRejectForeignOrLaunchActions() throws {
        var prefs = music()
        let buttons = try prefs.exportActiveProfile()
        prefs.assign(.musicOpen, to: .mouse(2))
        prefs.assign(.meetJoin, to: .mouse(2))
        prefs.assign(.send, to: .mouse(2))
        XCTAssertEqual(prefs.desktopAction(.mouse(2)), .musicPlayPause)
        prefs.assign(.musicMiniPlayer, to: .key(0))
        prefs.assign(.none, to: .mouse(2))
        XCTAssertEqual(try prefs.exportActiveProfile(), buttons)
        for other in [ApplicationProfile.chatGPT, .googleMeet, .voiceInput] {
            prefs.application = other
            XCTAssertTrue(plan(prefs).empty)
        }
        prefs.application = .appleMusic
        try prefs.importActiveProfile(buttons)
        XCTAssertEqual(prefs.desktopAction(.key(0)), .musicMiniPlayer)
        XCTAssertEqual(prefs.desktopAction(.mouse(2)), .none)
        prefs.musicDesktopBindings = ["mouse.2": .musicOpen, "key.0": .steer, "mouse.0": .musicQueue]
        XCTAssertTrue(plan(prefs).empty)
    }
}
