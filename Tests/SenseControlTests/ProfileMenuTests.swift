import AppKit
import XCTest

@testable import SenseControl

@MainActor
final class ProfileMenuTests: XCTestCase {
    // Exercise the actual menu selectors without starting the controller or presenting a window.
    private func buildMenu(_ app: SenseControlApp) -> NSMenu {
        _ = NSApplication.shared
        let menu = NSMenu()
        app.menuNeedsUpdate(menu)
        menu.update()
        return menu
    }

    func testQuickSwitchAndOverviewUseTheSameSavedSelection() throws {
        var saved = [Preferences]()
        let service = Service(preferences: Preferences(), save: { saved.append($0) })
        let app = SenseControlApp(service: service)
        let menu = buildMenu(app)
        XCTAssertTrue(try XCTUnwrap(menu.item(withTitle: "Profile")).isSectionHeader)
        let choices = menu.items.filter { $0.representedObject is String }
        XCTAssertEqual(choices.map(\.title), ["Off", "ChatGPT", "Google Meet", "General Input", "Apple Music"])
        XCTAssertEqual(choices.compactMap { $0.representedObject as? String },
            ["off", "chatGPT", "googleMeet", "voiceInput", "appleMusic"])
        XCTAssertNil(menu.item(withTitle: "Pause Controls"))
        XCTAssertNil(menu.item(withTitle: "Enable Controls"))
        XCTAssertEqual(choices.filter { $0.state == .on }.map(\.title), ["ChatGPT"])
        XCTAssertTrue(choices.allSatisfy { $0.isEnabled && $0.submenu == nil })
        menu.performActionForItem(at: menu.indexOfItem(withTitle: "ChatGPT"))
        XCTAssertTrue(saved.isEmpty)
        menu.performActionForItem(at: menu.indexOfItem(withTitle: "Google Meet"))
        XCTAssertEqual(saved.map(\.application), [.googleMeet])
        XCTAssertEqual(service.prefs.application, .googleMeet)
        app.menuNeedsUpdate(menu)
        XCTAssertEqual(menu.item(withTitle: "Google Meet")?.state, .on)
        XCTAssertEqual(menu.item(withTitle: "ChatGPT")?.state, .off)
        XCTAssertNotNil(menu.item(withTitle: "Open Google Meet"))
        menu.performActionForItem(at: menu.indexOfItem(withTitle: "General Input"))
        XCTAssertEqual(saved.map(\.application), [.googleMeet, .voiceInput])
        app.menuNeedsUpdate(menu)
        XCTAssertEqual(menu.item(withTitle: "General Input")?.state, .on)
        XCTAssertNil(menu.item(withTitle: "Voice Input"))
        XCTAssertEqual(menu.item(withTitle: "Google Meet")?.state, .off)
        XCTAssertNil(menu.item(withTitle: "Open ChatGPT"))
        XCTAssertNil(menu.item(withTitle: "Open Google Meet"))
        menu.performActionForItem(at: menu.indexOfItem(withTitle: "Apple Music"))
        app.menuNeedsUpdate(menu)
        XCTAssertEqual(saved.last?.controlSelection, .appleMusic)
        XCTAssertEqual(menu.item(withTitle: "Apple Music")?.state, .on)
        XCTAssertNil(menu.item(withTitle: "Language · Chinese"))
        XCTAssertNotNil(menu.item(withTitle: "Open Apple Music"))
        service.prefs.application = .chatGPT
        app.menuNeedsUpdate(menu)
        XCTAssertNil(menu.item(withTitle: "Open Apple Music"))
        XCTAssertEqual(menu.item(withTitle: "ChatGPT")?.state, .on)
        XCTAssertEqual(menu.item(withTitle: "Google Meet")?.state, .off)
        XCTAssertNotNil(menu.item(withTitle: "Open ChatGPT"))
        XCTAssertEqual(menu.items.filter { $0.representedObject is String }.count, choices.count)
    }

    func testLanguageSubmenuPersistsOnlyInVoiceInput() throws {
        var saved = [Preferences]()
        var preferences = Preferences()
        preferences.application = .voiceInput
        let service = Service(preferences: preferences, save: { saved.append($0) })
        let app = SenseControlApp(service: service)
        let menu = buildMenu(app)
        let choices = try XCTUnwrap(menu.item(withTitle: "Language · Chinese")?.submenu)
        XCTAssertEqual(choices.items.map(\.title), VoiceLanguage.allCases.map(\.name))
        XCTAssertEqual(choices.items.filter { $0.state == .on }.count, 1)
        choices.performActionForItem(at: choices.indexOfItem(withTitle: "Japanese"))
        XCTAssertEqual(saved.map(\.voiceLanguage), [.japanese])
        app.menuNeedsUpdate(menu)
        XCTAssertEqual(menu.item(withTitle: "Language · Japanese")?.submenu?.item(withTitle: "Japanese")?.state, .on)
        service.prefs.application = .chatGPT
        app.menuNeedsUpdate(menu)
        XCTAssertNil(menu.item(withTitle: "Language · Japanese"))
        XCTAssertEqual(service.prefs.voiceLanguage, .japanese)
    }

    func testQuickSwitchFromOffEnablesOnlyTheChosenProfileWithThePanelClosed() {
        var prefs = Preferences()
        prefs.enabled = false
        prefs[.square] = .undo
        prefs.application = .googleMeet
        prefs[.square] = .meetCheck
        var saved = [Preferences]()
        let service = Service(preferences: prefs, save: { saved.append($0) })
        service.tab = 3
        let app = SenseControlApp(service: service)
        let menu = buildMenu(app)
        XCTAssertEqual(menu.item(withTitle: "Off")?.state, .on)
        XCTAssertNil(menu.item(withTitle: "Open Google Meet"))
        menu.performActionForItem(at: menu.indexOfItem(withTitle: "ChatGPT"))
        XCTAssertEqual(saved.map(\.controlSelection), [.chatGPT])
        XCTAssertEqual(service.tab, 0)
        XCTAssertEqual(service.prefs[.square], .undo)
        XCTAssertTrue(service.prefs.enabled)
        service.tab = 1
        app.menuNeedsUpdate(menu)
        menu.performActionForItem(at: menu.indexOfItem(withTitle: "Google Meet"))
        XCTAssertEqual(service.tab, 1)
        XCTAssertEqual(service.prefs[.square], .meetCheck)
        XCTAssertTrue(service.prefs.enabled)
        XCTAssertEqual(saved.map(\.controlSelection), [.chatGPT, .googleMeet])
    }

    func testOffHidesProfileCommandsAndSelectingTheSameApplicationResumes() {
        for profile in ApplicationProfile.allCases {
            var prefs = Preferences()
            prefs.application = profile
            prefs.voiceLanguage = .japanese
            var saved = [Preferences]()
            let service = Service(preferences: prefs, save: { saved.append($0) })
            let app = SenseControlApp(service: service)
            let menu = buildMenu(app)
            menu.performActionForItem(at: menu.indexOfItem(withTitle: "Off"))
            app.menuNeedsUpdate(menu)
            let checked = menu.items.filter { $0.state == .on && $0.representedObject is String }
            XCTAssertEqual(checked.map(\.title), ["Off"])
            XCTAssertNil(menu.item(withTitle: "Language · Japanese"))
            XCTAssertNil(menu.item(withTitle: "Open ChatGPT"))
            XCTAssertNil(menu.item(withTitle: "Open Google Meet"))
            XCTAssertNil(menu.item(withTitle: "Open Apple Music"))
            XCTAssertNotNil(menu.item(withTitle: "Open Sense control"))
            XCTAssertEqual(service.prefs.application, profile)
            XCTAssertFalse(service.prefs.enabled)
            menu.performActionForItem(at: menu.indexOfItem(withTitle: "Off"))
            XCTAssertEqual(saved.map(\.controlSelection), [.off])
            menu.performActionForItem(at: menu.indexOfItem(withTitle: profile.name))
            XCTAssertEqual(saved.map(\.controlSelection), [.off, ControlSelection(profile)])
            XCTAssertEqual(service.prefs, prefs)
        }
    }

    func testProfileChangeWaitsForShortcutSheet() throws {
        let service = Service(preferences: Preferences(), save: { _ in XCTFail("Unexpected change") })
        let app = SenseControlApp(service: service)
        service.editing = .talk
        let menu = buildMenu(app)
        let entry = try XCTUnwrap(menu.item(withTitle: "Google Meet"))
        XCTAssertFalse(entry.isEnabled)
        XCTAssertFalse(try XCTUnwrap(menu.item(withTitle: "Off")).isEnabled)
        XCTAssertEqual(service.editing, .talk)
        service.editing = nil
        menu.update()
        XCTAssertTrue(entry.isEnabled)
    }

    func testRapidSwitchDoesNotReplayAHeldTrigger() {
        var prefs = Preferences()
        prefs.enabled = false
        var saved = [ApplicationProfile]()
        let service = Service(preferences: prefs, save: { saved.append($0.application) })
        let app = SenseControlApp(service: service)
        let menu = buildMenu(app)
        service.button(.r2, 1)
        for profile in [ApplicationProfile.googleMeet, .voiceInput, .chatGPT, .googleMeet] {
            menu.performActionForItem(at: menu.indexOfItem(withTitle: profile.name))
            app.menuNeedsUpdate(menu)
            let checked = menu.items.filter { $0.representedObject is String && $0.state == .on }
            XCTAssertEqual(checked.map(\.title), [profile.name])
            XCTAssertEqual(service.prefs.application, profile)
            service.button(.r2, 0.9)
            XCTAssertNil(service.lastKey)
            XCTAssertEqual(service.phase, .idle)
        }
        XCTAssertEqual(saved, [.googleMeet, .voiceInput, .chatGPT, .googleMeet])
        menu.performActionForItem(at: menu.indexOfItem(withTitle: "Off"))
        XCTAssertFalse(service.prefs.enabled)
        service.button(.r2, 0)
        XCTAssertTrue(service.keys.isEmpty)
        service.button(.r2, 1)
        XCTAssertEqual(service.lastKey, .r2)
    }
}
