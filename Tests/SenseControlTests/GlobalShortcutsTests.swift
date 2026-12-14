import AppKit
import GameController
import XCTest
@testable import ControllerCore
@testable import SenseControl

final class GlobalShortcutsTests: XCTestCase {
    func testUpgradePreservesCustomBindingsAndExportEvenWhenReserved() throws {
        var prefs = Preferences()
        prefs[.l1] = .send
        prefs[.options] = .steer
        let data = try JSONEncoder().encode(prefs)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("savedGlobalShortcuts"))
        prefs = try JSONDecoder().decode(Preferences.self, from: data)
        XCTAssertEqual(prefs.globalShortcuts.wheel, .l1)
        XCTAssertEqual(prefs.globalShortcuts.openPanel, .options)
        XCTAssertEqual(prefs.activeAction(for: .l1), .none)
        XCTAssertEqual(prefs.activeAction(for: .options), .none)
        XCTAssertEqual(prefs.exportProfile().buttons["l1"], .send)
        let map = ChatKeymap()
        XCTAssertTrue(map.matches("profile wheel", key: .l1, prefs: prefs))
        XCTAssertTrue(map.matches("overview", key: .options, prefs: prefs))
        XCTAssertFalse(map.matches("send", key: .l1, prefs: prefs))
        prefs.globalShortcuts.wheel = nil
        prefs.globalShortcuts.openPanel = nil
        let restored = try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(prefs))
        XCTAssertNil(restored.globalShortcuts.wheel)
        XCTAssertNil(restored.globalShortcuts.openPanel)
        XCTAssertEqual(restored.activeAction(for: .l1), .send)
        XCTAssertEqual(restored.activeAction(for: .options), .steer)
    }

    func testDefaultsLeaveBothGlobalButtonsFreeInAllProfiles() {
        var prefs = Preferences()
        for profile in ApplicationProfile.allCases {
            prefs.application = profile
            XCTAssertEqual(prefs[.l1], .none)
            XCTAssertEqual(prefs[.options], .none)
        }
        prefs.application = .chatGPT
        XCTAssertEqual(prefs.key(.undo), "Create")
        prefs.application = .googleMeet
        XCTAssertEqual(prefs.key(.meetCamera), "Create")
        prefs.application = .appleMusic
        XCTAssertEqual(prefs.key(.musicOpen), "R3")
        XCTAssertEqual(prefs.key(.musicPrevious), "←")
    }

    func testSwapReservationsIsAtomicAndOffAlwaysHasAFreeButton() {
        var p = Preferences()
        p.globalShortcuts.openPanel = .l1
        XCTAssertEqual(p.globalShortcuts.wheel, .options)
        XCTAssertEqual(p.globalShortcuts.openPanel, .l1)
        p.globalShortcuts.wheel = .l1
        XCTAssertEqual(p.globalShortcuts, GlobalShortcuts())
        for key in GlobalShortcuts.availableKeys {
            for other in GlobalShortcuts.availableKeys {
                var buttons = GlobalShortcuts()
                buttons.wheel = key
                buttons.openPanel = other
                XCTAssertNotEqual(buttons.wheel, buttons.openPanel)
                XCTAssertFalse(buttons.reserves(buttons.offKey))
            }
        }
        for key in [PadKey.up, .left, .right, .down] {
            p.globalShortcuts.wheel = key
            p.globalShortcuts.openPanel = key
            XCTAssertEqual(p.globalShortcuts, GlobalShortcuts())
        }
    }

    func testReservedKeySurvivesProfileResetImportAndDictationMove() throws {
        var prefs = Preferences()
        prefs.globalShortcuts.wheel = .r2
        prefs.globalShortcuts.openPanel = .square
        prefs.moveDictation(to: .square)
        XCTAssertEqual(prefs[.square], .steer)
        XCTAssertNil(prefs.key(.talk))
        prefs.moveDictation(to: .r1)
        XCTAssertEqual(prefs.key(.talk), "R1")
        XCTAssertEqual(prefs[.r2], .talk)
        for profile in ApplicationProfile.allCases {
            prefs.application = profile
            prefs.restoreDefaults()
            let data = try prefs.exportActiveProfile()
            try prefs.importActiveProfile(data)
            XCTAssertEqual(prefs.globalShortcuts.wheel, .r2)
            XCTAssertEqual(prefs.globalShortcuts.openPanel, .square)
            XCTAssertEqual(prefs.activeAction(for: .r2), .none)
            XCTAssertEqual(prefs.activeAction(for: .square), .none)
            XCTAssertEqual(data, try prefs.exportActiveProfile())
        }
    }
}

final class ProfileWheelInputTests: XCTestCase {
    private var input = ProfileWheelInput()
    private var shortcuts = GlobalShortcuts()

    private func press(_ key: PadKey, down: Bool = true, canSwitch: Bool = true) -> ProfileWheelInput.Effect {
        input.button(key, down: down, shortcuts: shortcuts, canSwitch: canSwitch)
    }

    private func begin() throws -> UInt64 {
        guard case .arm(let id) = press(try XCTUnwrap(shortcuts.wheel)) else {
            XCTFail("Expected the configured wheel button to arm the hold timer")
            return 0
        }
        return id
    }

    func testCardinalDirectionsAndOffCommitOnTriggerReleaseOnly() throws {
        for (button, choice) in [(PadKey.up, ControlSelection.chatGPT), (.right, .googleMeet),
                                  (.down, .voiceInput), (.left, .appleMusic), (.circle, .off)] {
            let id = try begin()
            XCTAssertTrue(input.reveal(id))
            XCTAssertEqual(press(button), .redraw)
            XCTAssertEqual(input.highlighted, choice)
            XCTAssertEqual(press(button, down: false), .consumed)
            XCTAssertTrue(input.visible)
            XCTAssertEqual(press(.l1, down: false), .dismiss(choice))
            XCTAssertFalse(input.visible)
            XCTAssertNil(input.highlighted)
        }
    }

    func testEarlyInputsDoNotReachAppAndShortTapNeverCommits() throws {
        let first = try begin()
        XCTAssertEqual(press(.down), .consumed)
        XCTAssertEqual(press(.cross), .consumed)
        XCTAssertEqual(press(.l1, down: false), .dismiss(nil))
        XCTAssertEqual(press(.down, down: false), .consumed)
        XCTAssertEqual(press(.cross, down: false), .consumed)
        let second = try begin()
        XCTAssertFalse(input.reveal(first))
        XCTAssertEqual(press(.right), .consumed)
        XCTAssertTrue(input.reveal(second))
        XCTAssertEqual(input.highlighted, .googleMeet)
        XCTAssertEqual(press(.l1, down: false), .dismiss(.googleMeet))
        XCTAssertEqual(press(.right, down: false), .consumed)
        XCTAssertEqual(press(.right), .passThrough)
    }

    func testStickNoiseAndReturnToCenterPreserveLatestDeliberateChoice() throws {
        let id = try begin()
        XCTAssertTrue(input.reveal(id))
        for value in [Stick(x: 0.3, y: -0.2), Stick(x: .nan), Stick(x: 0.70, y: 0.71)] {
            XCTAssertEqual(input.leftStick(value), .consumed)
            XCTAssertNil(input.highlighted)
        }
        XCTAssertEqual(input.leftStick(Stick(x: -0.8)), .redraw)
        XCTAssertEqual(input.highlighted, .appleMusic)
        XCTAssertEqual(press(.down), .redraw)
        XCTAssertEqual(input.leftStick(Stick(x: -0.9)), .consumed)
        XCTAssertEqual(input.highlighted, .voiceInput)
        XCTAssertEqual(input.leftStick(Stick()), .consumed)
        XCTAssertEqual(input.leftStick(Stick(y: 1)), .redraw)
        XCTAssertEqual(input.highlighted, .chatGPT)
        XCTAssertEqual(input.leftStick(Stick(y: -1)), .redraw)
        XCTAssertEqual(input.highlighted, .voiceInput)
        XCTAssertEqual(input.leftStick(Stick(x: 1)), .redraw)
        XCTAssertEqual(input.leftStick(Stick()), .consumed)
        XCTAssertEqual(press(.l1, down: false), .dismiss(.googleMeet))
        XCTAssertEqual(input.leftStick(Stick(y: 1)), .passThrough)
    }

    func testNoDirectionAndInterruptedHoldsNeverCommit() throws {
        let id = try begin()
        XCTAssertTrue(input.reveal(id))
        XCTAssertEqual(press(.l1, down: false), .dismiss(nil))
        let next = try begin()
        input.reset(held: [.l1])
        XCTAssertFalse(input.reveal(next))
        XCTAssertEqual(press(.l1, down: false), .consumed)
        XCTAssertEqual(press(.l1, canSwitch: false), .consumed)
        XCTAssertNil(input.trigger)
        XCTAssertEqual(press(.l1, down: false), .consumed)
        let last = try begin()
        XCTAssertTrue(input.reveal(last))
        XCTAssertEqual(press(.up), .redraw)
        XCTAssertEqual(press(.l1, down: false, canSwitch: false), .dismiss(nil))
    }

    func testPanelKeyCancelsWheelAndPreviouslyHeldActionsCanStillEnd() throws {
        shortcuts.wheel = .circle
        shortcuts.openPanel = .cross
        XCTAssertEqual(press(.r2), .passThrough)
        let id = try begin()
        XCTAssertTrue(input.reveal(id))
        XCTAssertEqual(press(.r2, down: false), .passThrough)
        XCTAssertEqual(press(.square), .redraw)
        XCTAssertEqual(input.highlighted, .off)
        XCTAssertEqual(press(.cross), .openOverview)
        XCTAssertFalse(input.visible)
        XCTAssertEqual(press(.circle, down: false), .consumed)
        XCTAssertEqual(press(.cross, down: false), .consumed)
        XCTAssertEqual(press(.square, down: false), .consumed)
    }
}

@MainActor
final class GlobalShortcutServiceTests: XCTestCase {
    func testPanelWorksFromEverySelectionWithoutChangingProfileOrReplayingATrigger() {
        _ = NSApplication.shared
        for profile in ControlSelection.allCases {
            var p = Preferences()
            p.controlSelection = profile
            p.globalShortcuts.openPanel = .r2
            let service = Service(preferences: p, save: { _ in XCTFail("Unexpected profile change") })
            service.tab = 2
            var shows = 0
            service.showOverview = { shows += 1 }
            for level: Float in [0.2, 0.6, 1, 0.35, 0.1] { service.button(.r2, level) }
            XCTAssertEqual(service.tab, 0)
            XCTAssertEqual(shows, 1)
            XCTAssertEqual(service.prefs.controlSelection, profile)
            XCTAssertEqual(service.phase, .idle)
            XCTAssertTrue(service.keys.isEmpty)
        }
    }

    func testVirtualControllerHoldFromOffThenStickAndDPadSwitchOnlyOnce() throws {
        _ = NSApplication.shared
        var p = Preferences()
        p.controlSelection = .off
        var saved = [ControlSelection]()
        let service = Service(preferences: p, save: { saved.append($0.controlSelection) })
        let pad = GCController.withExtendedGamepad()
        let profile = try XCTUnwrap(pad.extendedGamepad)
        let hub = ControllerHub()
        hub.onButton = service.button
        hub.onStick = service.stick
        hub.attach(pad, profile)
        defer { hub.detach() }
        let shown = expectation(description: "Wheel shown")
        var highlight: ControlSelection?
        var opened = 0
        service.showOverview = { opened += 1 }
        service.updateWheel = { wheel in
            if wheel.visible && highlight == nil && wheel.highlighted == nil { shown.fulfill() }
            highlight = wheel.highlighted
        }
        profile.leftShoulder.setValue(1)
        wait(for: [shown], timeout: 2)
        profile.leftThumbstick.setValueForXAxis(-1, yAxis: 0)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.08))
        XCTAssertEqual(highlight, .appleMusic)
        profile.rightThumbstick.setValueForXAxis(1, yAxis: 0)
        profile.dpad.up.setValue(1)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.08))
        XCTAssertEqual(highlight, .chatGPT)
        XCTAssertTrue(saved.isEmpty)
        profile.leftShoulder.setValue(0)
        profile.dpad.up.setValue(0)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.08))
        XCTAssertEqual(saved, [.chatGPT])
        XCTAssertEqual(opened, 0)
        XCTAssertTrue(service.keys.isEmpty)
        profile.buttonMenu.setValue(1)
        profile.buttonMenu.setValue(0)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.08))
        XCTAssertEqual(opened, 1)
        XCTAssertEqual(saved, [.chatGPT])
    }
}
