import ControllerCore
import XCTest

@testable import SenseControl

final class ProfileTests: XCTestCase {
    func testControllerCoreWorksWithArbitraryBindings() {
        var tracker = PressTracker<String>()
        XCTAssertEqual(tracker.change(.r2, value: 1, binding: "first")?.0, "first")
        XCTAssertEqual(tracker.change(.r2, value: 0, binding: "changed")?.0, "first")
        XCTAssertEqual(tracker.change(.r2, value: 1, binding: "changed")?.0, "changed")
    }
    func testProfileCanChangeShortcutCommandTargetAndTriggerWithoutChangingInput() throws {
        var profile = MappingProfile.builtIn
        profile.name = "Future version"
        profile.voiceMode = .hold
        profile.primaryBundle = "com.openai.test"
        profile.commands = ["new.dictation": .talk]
        profile.shortcuts["talk"] = "Ctrl+Option+G"
        profile.dictationLabels["start"] = ["Use microphone"]
        var p = Preferences()
        p.applyProfile(try MappingProfile.decode(profile.encoded()))
        XCTAssertEqual(p[.r2], .talk)
        XCTAssertEqual(p.openApp, "com.openai.test")
        XCTAssertEqual(p.dictationMode(for: p.openApp), .hold)
        XCTAssertEqual(ChatKeymap().shortcut(.talk, p)?.text, "Ctrl+Option+G")
        XCTAssertEqual(DictationButton(label: "Use microphone", profile: p.profile), .start)
        let settings = Data(#"[{"command":"new.dictation","key":"Ctrl+Shift+F"}]"#.utf8)
        let detected = ChatKeymap.parse(settings, profile: p.profile)
        XCTAssertEqual(detected.shortcut(.talk, p)?.text, "Ctrl+Shift+F")
        p.setShortcut(Shortcut(accelerator: "Command+Option+A"), for: .talk)
        XCTAssertEqual(detected.shortcut(.talk, p)?.text, "Option+Cmd+A")
        XCTAssertEqual(ChatKeymap().shortcut(.talk, Preferences())?.text, "Cmd+Shift+D")
    }
    func testProfileUpdatePreservesUserBindingsAndExportsThem() throws {
        var p = Preferences()
        p.moveDictation(to: .r1)
        p.setShortcut(Shortcut(accelerator: "Cmd+F7"), for: .talk)
        var next = MappingProfile.builtIn
        next.shortcuts["undo"] = "Cmd+Shift+U"
        p.applyProfile(next)
        XCTAssertEqual(p[.r1], .talk)
        XCTAssertEqual(p[.r2], .click)
        let exported = try MappingProfile.decode(p.exportProfile().encoded())
        XCTAssertEqual(exported.shortcuts["talk"], "Cmd+F7")
        XCTAssertEqual(exported.buttons["r1"], .talk)
        XCTAssertEqual(exported.shortcuts["undo"], "Cmd+Shift+U")
        let roundTrip = try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(p))
        XCTAssertEqual(p, roundTrip)
        p.restoreDefaults()
        XCTAssertEqual(p[.r2], .talk)
        XCTAssertEqual(p.profile, next)
        p.applyProfile(nil)
        XCTAssertEqual(p.profile, .builtIn)
    }
    func testRejectIncompleteAndDangerousMappings() {
        var bad = MappingProfile.builtIn
        bad.buttons["cross"] = nil
        XCTAssertThrowsError(try bad.validate())
        bad = .builtIn
        bad.shortcuts["talk"] = "Return"
        XCTAssertThrowsError(try bad.validate())
        bad = .builtIn
        bad.shortcuts["send"] = bad.shortcuts["talk"]
        XCTAssertThrowsError(try bad.validate())
        bad = .builtIn
        bad.primaryBundle = "com.apple.Terminal"
        XCTAssertThrowsError(try bad.validate())
        bad = .builtIn
        bad.dictationLabels["stop"] = ["Transcribe and send"]
        XCTAssertThrowsError(try bad.validate())
        XCTAssertThrowsError(try MappingProfile.decode(Data("bad json".utf8)))
    }
    func testDefaultProfile() throws {
        let p = try MappingProfile.decode(MappingProfile.builtIn.encoded())
        XCTAssertEqual(p.buttons.count, 17)
        XCTAssertEqual(p.voiceMode, .toggle)
        XCTAssertEqual(p.classicVoiceMode, .buttons)
        XCTAssertEqual(p.commands["composer.toggleDictation"], .talk)
        for (id, _) in p.shortcuts {
            let action = try XCTUnwrap(PadAction(rawValue: id))
            let stroke = try XCTUnwrap(p.shortcut(action))
            XCTAssertEqual(Shortcut(accelerator: stroke.text), stroke)
        }
    }
}
