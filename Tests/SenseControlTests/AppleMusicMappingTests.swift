import ControllerCore
import XCTest

@testable import SenseControl

final class AppleMusicMappingTests: XCTestCase {
    func testBundledMusicProfileCoversEveryControllerButton() throws {
        let profile = ApplicationProfile.appleMusic
        XCTAssertEqual(profile.fileName, "AppleMusic.json")
        let mapping = try MusicMapping.decode(XCTUnwrap(profile.bundledData()))
        XCTAssertEqual(mapping.application, profile)
        XCTAssertEqual(mapping.name, "Apple Music")
        let defaults: [PadKey: PadAction] = [
            .cross: .musicPlayPause, .circle: .musicStop, .square: .musicQueue, .triangle: .musicNowPlaying,
            .l1: .musicPrevious, .r1: .musicNext, .l2: .musicSeekBack, .r2: .musicSeekForward,
            .left: .musicPrevious, .right: .musicNext, .up: .musicVolumeUp, .down: .musicVolumeDown,
            .touch: .musicMiniPlayer, .options: .musicOpen, .create: .musicSearch, .l3: .none, .r3: .none,
        ]
        XCTAssertEqual(mapping.buttons.count, PadKey.allCases.count)
        for key in PadKey.allCases {
            XCTAssertEqual(mapping.buttons[key.rawValue], defaults[key], key.name)
        }
        XCTAssertTrue(profile.actions.contains(.musicVisualizer))
        XCTAssertTrue(profile.actions.allSatisfy { $0 == .none || $0.isMusic })
    }

    func testMusicSelectionOffAndLocalOverridesSurvivePersistence() throws {
        var prefs = Preferences()
        prefs[.cross] = .undo
        prefs.application = .googleMeet
        prefs[.cross] = .meetCheck
        prefs.application = .voiceInput
        prefs[.cross] = .left
        let legacy = try JSONEncoder().encode(prefs)
        XCTAssertFalse(String(decoding: legacy, as: UTF8.self).contains("musicBindings"))
        prefs = try JSONDecoder().decode(Preferences.self, from: legacy)
        prefs.controlSelection = .appleMusic
        XCTAssertEqual(prefs.application, .appleMusic)
        XCTAssertEqual(prefs[.cross], .musicPlayPause)
        XCTAssertFalse(prefs.permits(prefs.openApp))
        prefs[.cross] = .musicVisualizer
        prefs[.r2] = .none
        prefs.controlSelection = .off
        prefs = try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(prefs))
        XCTAssertEqual(prefs.controlSelection, .off)
        XCTAssertEqual(prefs.application, .appleMusic)
        prefs.controlSelection = .appleMusic
        XCTAssertEqual(prefs[.cross], .musicVisualizer)
        XCTAssertEqual(prefs[.r2], .none)
        prefs.restoreDefaults()
        XCTAssertEqual(prefs[.cross], .musicPlayPause)
        XCTAssertEqual(prefs[.r2], .musicSeekForward)
        prefs.application = .chatGPT
        XCTAssertEqual(prefs[.cross], .undo)
        prefs.application = .googleMeet
        XCTAssertEqual(prefs[.cross], .meetCheck)
        prefs.application = .voiceInput
        XCTAssertEqual(prefs[.cross], .left)
    }

    func testMusicImportExportKeepsOverridesAndRejectsWrongProfiles() throws {
        var prefs = Preferences()
        prefs.application = .appleMusic
        var mapping = MusicMapping.builtIn
        mapping.name = "Living Room"
        mapping.buttons["l3"] = .musicVisualizer
        prefs[.r2] = .musicNext
        try prefs.importActiveProfile(JSONEncoder().encode(mapping))
        XCTAssertEqual(prefs.mappingName, mapping.name)
        XCTAssertTrue(prefs.hasImportedMapping)
        let snapshot = try prefs.exportActiveProfile()
        let exported = try MusicMapping.decode(snapshot)
        XCTAssertEqual(exported.buttons["l3"], .musicVisualizer)
        XCTAssertEqual(exported.buttons["r2"], .musicNext)
        XCTAssertThrowsError(try MeetMapping.decode(snapshot))
        XCTAssertThrowsError(try VoiceInputMapping.decode(snapshot))
        for target in [ApplicationProfile.chatGPT, .googleMeet, .voiceInput] {
            let other = try XCTUnwrap(target.bundledData())
            XCTAssertThrowsError(try prefs.importActiveProfile(other))
        }
        for wrong: PadAction? in [nil, .talk, .send, .right, .meetJoin, .open] {
            mapping.buttons["r2"] = wrong
            XCTAssertThrowsError(try prefs.importActiveProfile(JSONEncoder().encode(mapping)))
        }
        XCTAssertEqual(try prefs.exportActiveProfile(), snapshot)
        prefs.restoreDefaults()
        XCTAssertEqual(prefs[.l3], .musicVisualizer)
        XCTAssertEqual(prefs[.r2], .musicSeekForward)
        prefs.useActiveBuiltIn()
        XCTAssertFalse(prefs.hasImportedMapping)
        XCTAssertEqual(prefs[.l3], .none)
    }

    func testMusicActionsCannotBecomeChatGPTButtonsOrCommands() throws {
        for music in PadAction.allCases.filter(\.isMusic) {
            XCTAssertFalse(music.usesShortcut)
            for profile in [ApplicationProfile.chatGPT, .voiceInput, .googleMeet] {
                XCTAssertFalse(profile.accepts(music))
            }
        }
        var invalid = MappingProfile.builtIn
        invalid.buttons["r2"] = .musicOpen
        XCTAssertThrowsError(try MappingProfile.decode(JSONEncoder().encode(invalid)))
        invalid = .builtIn
        invalid.commands["composer.submit"] = .musicPlayPause
        XCTAssertThrowsError(try MappingProfile.decode(JSONEncoder().encode(invalid)))
        var prefs = Preferences()
        prefs.application = .appleMusic
        prefs[.cross] = .send
        prefs[.r1] = .meetMic
        XCTAssertEqual(prefs[.cross], .musicPlayPause)
        XCTAssertEqual(prefs[.r1], .musicNext)
    }
}
