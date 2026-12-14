import XCTest

@testable import SenseControl

final class ControlSelectionTests: XCTestCase {
    func testOnlyOffHasNoApplicationAndAllActiveIdentifiersStayStable() {
        XCTAssertNil(ControlSelection.off.application)
        XCTAssertEqual(ControlSelection.allCases.compactMap(\.application), ApplicationProfile.allCases)
        for profile in ApplicationProfile.allCases {
            let choice = ControlSelection(profile)
            XCTAssertEqual(choice.name, profile.name)
            XCTAssertEqual(choice.id, profile.rawValue)
            XCTAssertEqual(choice.application, profile)
        }
    }

    func testPausedPreferencesRoundTripOldStorageAndDoNotRegisterDesktopMappings() throws {
        var prefs = Preferences()
        prefs.application = .voiceInput
        prefs.voiceLanguage = .english
        prefs[.square] = .up
        prefs.assign(.talk, to: .key(0))
        prefs.assign(.send, to: .mouse(3))
        let active = prefs
        prefs.enabled = false
        let data = try JSONEncoder().encode(prefs)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("controlSelection"))
        var loaded = try JSONDecoder().decode(Preferences.self, from: data)
        XCTAssertEqual(loaded.controlSelection, .off)
        XCTAssertTrue(DesktopPlan(prefs: loaded, keymap: ChatKeymap(), keyboardPresent: true, mousePresent: true).empty)
        loaded.controlSelection = .googleMeet
        XCTAssertEqual(loaded.application, .googleMeet)
        XCTAssertTrue(loaded.enabled)
        XCTAssertNil(loaded.activeDesktopBindings)
        loaded.controlSelection = .off
        XCTAssertEqual(loaded.application, .googleMeet)
        loaded.controlSelection = .voiceInput
        XCTAssertEqual(loaded, active)
    }

    func testOffPreservesMappingsAndLegacyImplicitChatGPT() {
        var prefs = Preferences()
        prefs[.square] = .undo
        prefs.assign(.steer, to: .mouse(4))
        let active = prefs
        prefs.controlSelection = .off
        XCTAssertFalse(prefs.enabled)
        XCTAssertEqual(prefs.application, .chatGPT)
        XCTAssertFalse(prefs.permits(prefs.profile.primaryBundle))
        prefs.controlSelection = .chatGPT
        XCTAssertEqual(prefs, active)
    }
}
