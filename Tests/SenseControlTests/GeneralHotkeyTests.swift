import Carbon.HIToolbox
import XCTest

@testable import SenseControl

final class GeneralHotkeyTests: XCTestCase {
    private let a = UInt16(kVK_ANSI_A)
    private let f = UInt16(kVK_F12)

    func testRegularKeyRequiresCommandControlOrOption() {
        let choices = GeneralHotkey.choices(for: a)
        XCTAssertEqual(choices.count, 14)
        XCTAssertEqual(Set(choices.compactMap { GeneralHotkey.carbon($0, for: a) }).count, 14)
        for flags: CGEventFlags in [[], .maskShift, .maskSecondaryFn, [.maskCommand, .maskAlphaShift]] {
            XCTAssertNil(GeneralHotkey.carbon(flags, for: a))
        }
        XCTAssertEqual(GeneralHotkey.carbon(GeneralHotkey.defaultFlags, for: a), UInt32(controlKey | optionKey))
        XCTAssertEqual(GeneralHotkey.carbon([.maskCommand, .maskShift], for: a), UInt32(cmdKey | shiftKey))
        XCTAssertEqual(GeneralHotkey.carbon([.maskControl, .maskCommand, .maskAlternate, .maskShift], for: a),
            UInt32(controlKey | cmdKey | optionKey | shiftKey))
    }

    func testOnlyFunctionKeysMayBeRegisteredAloneOrWithShift() {
        let functions = [kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
            kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20].map(UInt16.init)
        XCTAssertEqual(Shortcut.generalNames.keys.filter { GeneralHotkey.carbon([], for: $0) != nil }.sorted(),
            functions.sorted())
        for code in functions {
            XCTAssertEqual(GeneralHotkey.choices(for: code).count, 16)
            XCTAssertEqual(GeneralHotkey.carbon([], for: code), 0)
            XCTAssertEqual(GeneralHotkey.carbon(.maskShift, for: code), UInt32(shiftKey))
        }
    }

    func testOverridesRoundTripByKeyAndStayInGeneral() throws {
        var prefs = Preferences()
        prefs.application = .voiceInput
        let source = ChatInput.desktop(.key(f))
        XCTAssertEqual(prefs.generalInputName(source), "⌃⌥F12")
        prefs.setGeneralModifiers([], for: f)
        prefs.setGeneralModifiers([.maskCommand, .maskShift], for: a)
        let data = try JSONEncoder().encode(prefs)
        prefs = try JSONDecoder().decode(Preferences.self, from: data)
        XCTAssertEqual(prefs.generalInputName(source), "F12")
        XCTAssertEqual(prefs.generalInputName(.desktop(.key(a))), "⇧⌘A")
        XCTAssertEqual(prefs.generalInputName(.desktop(.mouse(2))), DesktopTrigger.mouse(2).title)
        for profile in [ApplicationProfile.chatGPT, .googleMeet, .appleMusic] {
            prefs.application = profile
            XCTAssertEqual(prefs.generalInputName(source), source.name)
            XCTAssertEqual(prefs.generalModifiers(f), GeneralHotkey.defaultFlags)
            prefs.setGeneralModifiers(.maskCommand, for: f)
        }
        prefs.application = .voiceInput
        XCTAssertEqual(prefs.generalModifiers(f), [])
        prefs.setGeneralModifiers(GeneralHotkey.defaultFlags, for: f)
        XCTAssertEqual(prefs.generalHotkeys?.count, 1)
        prefs.setGeneralModifiers(GeneralHotkey.defaultFlags, for: a)
        XCTAssertNil(prefs.generalHotkeys)
    }

    func testInvalidOverridesNeverClaimBareLettersOrUnknownKeys() {
        var prefs = Preferences()
        prefs.application = .voiceInput
        prefs.setGeneralModifiers([], for: a)
        prefs.setGeneralModifiers(.maskShift, for: a)
        prefs.setGeneralModifiers(.maskCommand, for: UInt16.max)
        XCTAssertNil(prefs.generalHotkeys)
        prefs.generalHotkeys = [DesktopTrigger.key(a).id: 0, DesktopTrigger.key(f).id: UInt64.max]
        XCTAssertEqual(prefs.generalModifiers(a), GeneralHotkey.defaultFlags)
        XCTAssertEqual(prefs.generalModifiers(f), GeneralHotkey.defaultFlags)
    }
}
