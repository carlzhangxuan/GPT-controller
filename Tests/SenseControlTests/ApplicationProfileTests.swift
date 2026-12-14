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
        XCTAssertEqual(prefs[.create], .meetCamera)
        prefs[.create] = .none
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
        XCTAssertEqual(prefs[.create], .meetCamera)
        XCTAssertEqual(prefs[.circle], .none)
        XCTAssertEqual(prefs.pointerSpeed, 1050)
    }

    func testMeetDefaultsActionsAndSearchAreScoped() throws {
        var p = Preferences()
        p.application = .googleMeet
        XCTAssertEqual(p[.r2], .meetHoldMic)
        XCTAssertEqual(p[.r1], .meetMic)
        XCTAssertEqual(p[.create], .meetCamera)
        XCTAssertEqual(p[.l2], .meetHoldCamera)
        XCTAssertEqual(p[.square], .none)
        XCTAssertEqual(p[.triangle], .meetCheck)
        XCTAssertEqual(p[.cross], .meetJoin)
        XCTAssertEqual(PadKey.allCases.filter { p[$0] != .none }.count, 6)
        XCTAssertEqual(p.application.actions, [.none, .meetMic, .meetHoldMic, .meetCamera, .meetHoldCamera, .meetCheck, .meetJoin])
        let map = ChatKeymap()
        for (term, key) in [("mute", PadKey.r2), ("video", .create), ("⌘E", .l2), ("Cmd+D", .r1), ("test", .triangle), ("hold", .cross)] {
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

    func testVoiceInputOffersOnlyDictationReturnAndArrows() throws {
        var p = Preferences()
        p.setShortcut(Shortcut(accelerator: "Cmd+Return"), for: .send)
        p.holdSendMilliseconds = 500
        p.application = .voiceInput
        XCTAssertEqual(p.application.fileName, "GeneralInput.json")
        XCTAssertEqual(p.mappingName, "General Input")
        XCTAssertEqual(p.application.actions, [.none, .talk, .send, .up, .down, .left, .right])
        let defaults: [PadKey: PadAction] = [
            .r2: .talk, .cross: .send, .up: .up, .down: .down, .left: .left, .right: .right,
        ]
        let map = ChatKeymap()
        for key in PadKey.allCases {
            XCTAssertEqual(p[key], defaults[key] ?? .none)
            XCTAssertNil(map.shortcut(p[key], p))
        }
        XCTAssertFalse(p.permits(p.openApp))
        XCTAssertFalse(map.canPressDraftSend(p))
        for (term, key) in [("Apple", PadKey.r2), ("return", .cross), ("history", .up), ("suggestion", .right)] {
            XCTAssertTrue(map.matches(term, key: key, prefs: p))
        }
        for term in ["Steer", "meet", "GPT", "Cmd+Return"] {
            XCTAssertFalse(PadKey.allCases.contains { map.matches(term, key: $0, prefs: p) })
        }
        p[.r2] = .meetMic
        p[.cross] = .steer
        XCTAssertEqual(p[.r2], .talk)
        XCTAssertEqual(p[.cross], .send)
    }

    func testGeneralInputAcceptsLegacyProfilesAndPreservesCustomNames() throws {
        var p = Preferences()
        p.application = .voiceInput
        p.voiceLanguage = .japanese
        p[.r2] = .left
        var legacy = VoiceInputMapping.builtIn
        legacy.name = "Voice Input"
        legacy.buttons["l1"] = .talk
        p.importedVoice = legacy
        let saved = try JSONEncoder().encode(p)
        let stored = try XCTUnwrap(JSONSerialization.jsonObject(with: saved) as? [String: Any])
        XCTAssertEqual(stored["selectedApplication"] as? String, "voiceInput")
        p = try JSONDecoder().decode(Preferences.self, from: saved)
        XCTAssertEqual(p.application, .voiceInput)
        XCTAssertEqual(p.application.name, "General Input")
        XCTAssertEqual(p.activityName, "General Input")
        XCTAssertEqual(p.mappingName, "General Input")
        XCTAssertEqual(p.voiceLanguage, .japanese)
        XCTAssertEqual(p[.l1], .talk)
        XCTAssertEqual(p[.r2], .left)
        try p.importActiveProfile(JSONEncoder().encode(legacy))
        let exported = try VoiceInputMapping.decode(p.exportActiveProfile())
        XCTAssertEqual(exported.name, "General Input")
        XCTAssertEqual(exported.application.rawValue, "voiceInput")
        XCTAssertEqual(exported.buttons["l1"], .talk)
        XCTAssertEqual(exported.buttons["r2"], .left)
        legacy.name = "Voice Input for Terminal"
        try p.importActiveProfile(JSONEncoder().encode(legacy))
        XCTAssertEqual(p.mappingName, legacy.name)
    }

    func testVoiceLanguageAndRemapsSurviveUpgradeAndProfileSwitches() throws {
        var original = Preferences()
        original[.cross] = .undo
        original.application = .googleMeet
        original[.r2] = .meetCheck
        let saved = try JSONEncoder().encode(original)
        XCTAssertFalse(String(decoding: saved, as: UTF8.self).contains("selectedVoiceLanguage"))
        var p = try JSONDecoder().decode(Preferences.self, from: saved)
        XCTAssertEqual(p.voiceLanguage, .chinese)
        XCTAssertEqual(VoiceLanguage.allCases.map(\.rawValue), ["zh-CN", "en-US", "ja-JP"])
        p.application = .voiceInput
        p.globalShortcuts.wheel = .create
        p.moveDictation(to: .l1)
        p[.cross] = .left
        for language in VoiceLanguage.allCases {
            p.voiceLanguage = language
            p = try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(p))
            XCTAssertEqual(p.application, .voiceInput)
            XCTAssertEqual(p.voiceLanguage, language)
            XCTAssertEqual(p.voiceLanguage.locale, Locale(identifier: language.rawValue))
            XCTAssertEqual(p[.l1], .talk)
            XCTAssertEqual(p[.r2], .none)
            XCTAssertEqual(p[.cross], .left)
        }
        p.application = .chatGPT
        XCTAssertEqual(p[.cross], .undo)
        p.application = .googleMeet
        XCTAssertEqual(p[.r2], .meetCheck)
        p.restoreDefaults()
        p.application = .voiceInput
        XCTAssertEqual(p[.cross], .left)
        p.restoreDefaults()
        XCTAssertEqual(p[.cross], .send)
        XCTAssertEqual(p[.r2], .talk)
        XCTAssertEqual(p.voiceLanguage, .japanese)
        p.application = .chatGPT
        XCTAssertEqual(p[.cross], .undo)
    }

    func testVoiceInputImportExportKeepsLocalOverridesAndValidatesTarget() throws {
        var p = Preferences()
        let chat = try p.exportActiveProfile()
        p.application = .googleMeet
        let meet = try p.exportActiveProfile()
        p.application = .voiceInput
        p.voiceLanguage = .english
        p[.left] = .right
        var voice = VoiceInputMapping.builtIn
        voice.name = "Terminal"
        voice.buttons["l3"] = .up
        try p.importActiveProfile(JSONEncoder().encode(voice))
        XCTAssertEqual(p.mappingName, "Terminal")
        XCTAssertTrue(p.hasImportedMapping)
        let exported = try p.exportActiveProfile()
        let restored = try VoiceInputMapping.decode(exported)
        XCTAssertEqual(restored.buttons["l3"], .up)
        XCTAssertEqual(restored.buttons["left"], .right)
        XCTAssertThrowsError(try MeetMapping.decode(exported))
        XCTAssertThrowsError(try p.importActiveProfile(meet))
        XCTAssertThrowsError(try p.importActiveProfile(chat))
        for action: PadAction? in [nil, .steer, .click, .meetJoin, .open, .paste] {
            voice.buttons["cross"] = action
            XCTAssertThrowsError(try p.importActiveProfile(JSONEncoder().encode(voice)))
        }
        XCTAssertEqual(try p.exportActiveProfile(), exported)
        p.restoreDefaults()
        XCTAssertEqual(p[.left], .left)
        XCTAssertEqual(p[.l3], .up)
        p.useActiveBuiltIn()
        XCTAssertFalse(p.hasImportedMapping)
        XCTAssertEqual(p[.l3], .none)
        XCTAssertEqual(p.voiceLanguage, .english)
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
        XCTAssertEqual(p[.create], .meetCamera)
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
