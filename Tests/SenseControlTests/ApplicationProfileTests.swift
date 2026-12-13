import ControllerCore
import XCTest

@testable import SenseControl

final class ApplicationProfileTests: XCTestCase {
    func testUpgradeAndRoundTripKeepIndependentBindingsAndPreferences() throws {
        var old = Preferences()
        old.pointerSpeed = 1050
        old[.square] = .undo
        old.openApp = old.profile.classicBundle
        old.allowBoth = false
        old.holdSendMilliseconds = 750
        old.summonForDictation = false
        old.setShortcut(Shortcut(accelerator: "Cmd+F6"), for: .talk)
        let data = try JSONEncoder().encode(old)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("selectedApplication"))
        var prefs = try JSONDecoder().decode(Preferences.self, from: data)
        XCTAssertEqual(prefs.application, .chatGPT)
        let chat = try prefs.exportActiveProfile()
        prefs.application = .googleMeet
        XCTAssertNil(ChatKeymap().shortcut(.talk, prefs))
        XCTAssertFalse(prefs.permits(old.openApp))
        XCTAssertEqual(prefs.launchName, "Google Meet")
        XCTAssertNil(prefs.key(.send))
        XCTAssertEqual(prefs[.l1], .meetCamera)
        prefs[.l1] = .none
        prefs[.circle] = .meetCamera
        let stored = try JSONEncoder().encode(prefs)
        prefs = try JSONDecoder().decode(Preferences.self, from: stored)
        XCTAssertEqual(prefs.application, .googleMeet)
        XCTAssertEqual(prefs.key(.meetCamera), "○")
        prefs.application = .chatGPT
        XCTAssertEqual(try prefs.exportActiveProfile(), chat)
        XCTAssertEqual(prefs[.square], .undo)
        XCTAssertEqual(prefs[.circle], .cancel)
        XCTAssertEqual(prefs.launchName, "ChatGPT Classic")
        XCTAssertFalse(prefs.canSummon)
        XCTAssertTrue(prefs.permits(old.openApp))
        prefs.restoreDefaults()
        prefs.application = .googleMeet
        XCTAssertEqual(prefs[.circle], .meetCamera)
        prefs.restoreDefaults()
        XCTAssertEqual(prefs[.l1], .meetCamera)
        XCTAssertEqual(prefs[.circle], .none)
        XCTAssertEqual(prefs.pointerSpeed, 1050)
    }

    func testMeetDefaultsActionsAndSearchAreScoped() throws {
        var p = Preferences()
        p.application = .googleMeet
        XCTAssertEqual(p[.r2], .meetHoldMic)
        XCTAssertEqual(p[.r1], .meetMic)
        XCTAssertEqual(p[.l1], .meetCamera)
        XCTAssertEqual(p[.l2], .meetHoldCamera)
        XCTAssertEqual(p[.square], .none)
        XCTAssertEqual(p[.triangle], .meetCheck)
        XCTAssertEqual(p[.cross], .meetJoin)
        XCTAssertEqual(PadKey.allCases.filter { p[$0] != .none }.count, 6)
        XCTAssertEqual(p.application.actions, [.none, .meetMic, .meetHoldMic, .meetCamera, .meetHoldCamera, .meetCheck, .meetJoin])
        let map = ChatKeymap()
        for (term, key) in [("mute", PadKey.r2), ("video", .l1), ("⌘E", .l2), ("Cmd+D", .r1), ("test", .triangle), ("hold", .cross)] {
            XCTAssertTrue(map.matches(term, key: key, prefs: p))
        }
        for term in ["send", "steer", "dictate", "Cmd+Shift+D"] {
            XCTAssertFalse(PadKey.allCases.contains { map.matches(term, key: $0, prefs: p) })
        }
        p[.r2] = .talk
        XCTAssertEqual(p[.r2], .meetHoldMic)
        p.application = .chatGPT
        p[.r2] = .meetMic
        XCTAssertEqual(p[.r2], .talk)
        XCTAssertFalse(p.application.actions.contains(where: \.isMeet))
    }

    func testImportedProfilesAndResetsAreIndependent() throws {
        var p = Preferences()
        var chat = MappingProfile.builtIn
        chat.name = "Custom chat"
        try p.importActiveProfile(chat.encoded())
        p.holdSendMilliseconds = 1000
        p.steerActivation = .press
        p.application = .googleMeet
        XCTAssertFalse(p.hasImportedMapping)
        var meet = MeetMapping.builtIn
        meet.name = "Custom Meet"
        meet.buttons["l1"] = .meetCheck
        p[.r2] = .meetCamera
        try p.importActiveProfile(JSONEncoder().encode(meet))
        XCTAssertTrue(p.hasImportedMapping)
        XCTAssertEqual(p.mappingName, meet.name)
        XCTAssertEqual(p[.l1], .meetCheck)
        let exported = try MeetMapping.decode(p.exportActiveProfile())
        XCTAssertEqual(exported.buttons["r2"], .meetCamera)
        p.restoreDefaults()
        XCTAssertEqual(p[.r2], .meetHoldMic)
        XCTAssertEqual(p[.l1], .meetCheck)
        p.useActiveBuiltIn()
        XCTAssertEqual(p[.l1], .meetCamera)
        p.application = .chatGPT
        XCTAssertEqual(p.mappingName, chat.name)
        XCTAssertEqual(p.holdSendMilliseconds, 1000)
        XCTAssertEqual(p.steerActivation, .press)
    }

    func testWrongApplicationAndInvalidActionsNeverReplaceMapping() throws {
        var p = Preferences()
        let chat = try p.exportActiveProfile()
        let meet = try JSONEncoder().encode(MeetMapping.builtIn)
        XCTAssertThrowsError(try p.importActiveProfile(meet))
        var invalid = MappingProfile.builtIn
        invalid.buttons["r2"] = .meetJoin
        XCTAssertThrowsError(try invalid.validate())
        p.application = .googleMeet
        XCTAssertThrowsError(try p.importActiveProfile(chat))
        for invalidAction: PadAction? in [nil, .send, .talk, .click] {
            var bad = MeetMapping.builtIn
            bad.buttons["r2"] = invalidAction
            XCTAssertThrowsError(try p.importActiveProfile(JSONEncoder().encode(bad)))
        }
        XCTAssertFalse(p.hasImportedMapping)
        XCTAssertEqual(p[.r2], .meetHoldMic)
    }

    func testServiceSwitchClearsStatusAndPreservesHeldTriggerUntilRelease() {
        var p = Preferences()
        p.enabled = false
        var saved = [Preferences]()
        let s = Service(preferences: p, save: { saved.append($0) })
        s.status = "Old message"
        s.button(.r2, 1)
        s.prefs.application = .googleMeet
        XCTAssertEqual(saved.last?.application, .googleMeet)
        XCTAssertEqual(s.status, "")
        XCTAssertNil(s.lastKey)
        s.button(.r2, 0.8)
        XCTAssertNil(s.lastKey)
        s.button(.r2, 0)
        XCTAssertTrue(s.keys.isEmpty)
        s.button(.r2, 1)
        XCTAssertEqual(s.lastKey, .r2)
        XCTAssertEqual(s.prefs[.r2], .meetHoldMic)
        XCTAssertEqual(s.phase, .idle)
    }
}
