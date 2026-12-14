import Carbon.HIToolbox
import ControllerCore
import XCTest
@testable import SenseControl

final class GeneralActionTests: XCTestCase {
    let f8 = UInt16(kVK_F8)
    let abc = UInt16(kVK_ANSI_A)
    var prefs: Preferences {
        var p = Preferences()
        p.application = .voiceInput
        return p
    }
    let sample = GeneralAction.sequence([
        .init(shortcut: GeneralPreset.lineStart.shortcut, delayMS: 0),
        .init(shortcut: GeneralPreset.selectLineEnd.shortcut, delayMS: 80),
        .init(shortcut: GeneralPreset.copy.shortcut, delayMS: 100),
    ])

    func testControllerDesktopAndMouseAreIndependentAndLegacySafe() throws {
        var p = prefs
        let keyboard = ChatInput.desktop(.key(f8))
        let mouse = ChatInput.desktop(.mouse(3))
        p.assignGeneral(sample, to: .pad(.square))
        p.assignGeneral(.application("/Applications/Music.app"), to: keyboard)
        p.setGeneralModifiers([], for: f8)
        p.assignGeneral(.preset(.clearScreen), to: mouse)
        let saved = try JSONEncoder().encode(p)
        XCTAssertFalse(String(decoding: saved, as: UTF8.self).contains("\"generalAction\""))
        p = try JSONDecoder().decode(Preferences.self, from: saved)
        XCTAssertEqual(p.generalAction(for: .pad(.square)), sample)
        XCTAssertEqual(p[.square], .generalAction)
        XCTAssertEqual(p.generalInputName(keyboard), "F8")
        XCTAssertEqual(p.desktopAction(.key(f8)), .generalAction)
        XCTAssertEqual(p.generalLabel(for: keyboard), "Open Music")
        XCTAssertTrue(p.generalTestSources.contains(keyboard))
        for other in [ApplicationProfile.chatGPT, .googleMeet, .appleMusic] {
            p.application = other
            XCTAssertNil(p.generalAction(for: .pad(.square)))
            XCTAssertNotEqual(p[.square], .generalAction)
            XCTAssertNil(p.generalAction(for: keyboard))
            XCTAssertTrue(p.generalOutputs.isEmpty)
            XCTAssertFalse(other.accepts(.generalAction))
            p.restoreDesktop(mouse: true)
        }
        p.application = .voiceInput
        XCTAssertEqual(p.generalAction(for: mouse), .preset(.clearScreen))
        p.restoreDesktop(mouse: false)
        XCTAssertNil(p.generalAction(for: keyboard))
        XCTAssertNil(p.generalHotkeys)
        XCTAssertTrue(p.hasDesktopInputs)
        p.restoreDesktop(mouse: true)
        XCTAssertFalse(p.hasDesktopInputs)
        XCTAssertEqual(p.generalAction(for: .pad(.square)), sample)
        p.restoreDefaults()
        XCTAssertNil(p.generalBindings)
    }

    func testUntrustedProfileCannotBindScriptsAndLocalOverridesAreNotPortable() throws {
        var p = prefs
        let local = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString + ".sh")
        defer { try? FileManager.default.removeItem(at: local) }
        try Data("exit 0".utf8).write(to: local)
        p.assignGeneral(.script(try GeneralScript.select(local)), to: .pad(.cross))
        let exported = try p.exportActiveProfile()
        XCTAssertFalse(String(decoding: exported, as: UTF8.self).contains(local.path))
        var imported = prefs
        try imported.importActiveProfile(exported)
        XCTAssertEqual(imported[.cross], .none)
        let malformed = String(decoding: exported, as: UTF8.self).replacingOccurrences(of: "\"none\"", with: "\"generalAction\"")
        XCTAssertThrowsError(try imported.importActiveProfile(Data(malformed.utf8)))
        XCTAssertNil(imported.generalBindings)
        try p.importActiveProfile(exported)
        XCTAssertEqual(p[.cross], .generalAction)
        p[.cross] = .send
        XCTAssertNil(p.generalBindings)
        XCTAssertEqual(p[.cross], .send)
    }

    func testMoveDictationSwapsCustomActionsAndRespectsTheWheel() {
        var p = prefs
        p.assignGeneral(sample, to: .pad(.triangle))
        p.moveDictation(to: .triangle)
        XCTAssertEqual(p.generalAction(for: .pad(.r2)), sample)
        XCTAssertEqual(p[.triangle], .talk)
        p.assignGeneral(.preset(.spotlight), to: .pad(.l1))
        XCTAssertNil(p.generalAction(for: .pad(.l1)))
        p.globalShortcuts.wheel = .r2
        XCTAssertEqual(p.activeAction(for: .r2), .none)
        XCTAssertEqual(p.testEvent(for: .pad(.r2)).steps, [])
        p.globalShortcuts.wheel = .l1
        XCTAssertEqual(p.activeAction(for: .r2), .generalAction)
    }

    func testGeneralTriggersRegisterOutsideTextFieldsWithoutTakingOverVoiceOrReturn() throws {
        var p = prefs
        p.assign(.talk, to: .mouse(2))
        p.assign(.send, to: .key(abc))
        p.assignGeneral(.preset(.spotlight), to: .desktop(.mouse(3)))
        p.assignGeneral(sample, to: .desktop(.key(f8)))
        p.setGeneralModifiers([], for: f8)
        func target(secure: Bool = false, editable: Bool = false, pid: pid_t = 3) -> DesktopTarget? {
            DesktopTarget.resolve(prefs: p, pid: pid, bundle: "com.apple.finder", ownPID: 7,
                link: MeetLink(), secure: secure, editable: editable)
        }
        XCTAssertNil(target(secure: true))
        XCTAssertNil(target(pid: 7))
        XCTAssertEqual(target()?.generalOnly, true)
        XCTAssertEqual(target(editable: true)?.generalOnly, false)
        let outside = DesktopPlan(prefs: p, keymap: ChatKeymap(), keyboardPresent: true,
            mousePresent: true, generalOnly: true)
        XCTAssertEqual(outside.keys, [f8])
        XCTAssertEqual(outside.modifiers[f8], [])
        XCTAssertEqual(outside.mouse, [3])
        let inside = DesktopPlan(prefs: p, keymap: ChatKeymap(), keyboardPresent: true, mousePresent: true)
        XCTAssertEqual(inside.keys, [abc, f8])
        XCTAssertEqual(inside.mouse, [2, 3])
        p.controlSelection = .off
        XCTAssertNil(target())
        XCTAssertTrue(DesktopPlan(prefs: p, keymap: ChatKeymap(), keyboardPresent: true, mousePresent: true).empty)
    }

    func testRecursiveKeyAndSequenceOutputsAreNotGrabbed() {
        var p = prefs
        let source = ChatInput.desktop(.key(f8))
        p.setGeneralModifiers([], for: f8)
        p.assignGeneral(.shortcut(Shortcut(KeyStroke(Int(f8)))), to: source)
        XCTAssertTrue(p.generalOutputs.contains(f8))
        XCTAssertTrue(p.testEvent(for: source).steps.isEmpty)
        let plan = DesktopPlan(prefs: p, keymap: ChatKeymap(), keyboardPresent: true, mousePresent: true)
        XCTAssertEqual(plan.conflicts, [.key(f8)])
        XCTAssertTrue(plan.keys.isEmpty)
        p.setGeneralModifiers(.maskCommand, for: f8)
        XCTAssertTrue(p.generalOutputs.isEmpty)
        p.assignGeneral(.sequence([.init(shortcut: Shortcut(KeyStroke(Int(f8), .maskCommand)), delayMS: 0)]),
            to: .desktop(.mouse(2)))
        XCTAssertEqual(p.generalOutputs, [f8])
        p.assign(.none, to: .mouse(2))
        XCTAssertTrue(p.generalOutputs.isEmpty)
    }

    func testValidationRejectsInvalidStepsAndKeepsExistingMapping() {
        var p = prefs
        for preset in GeneralPreset.allCases { XCTAssertTrue(GeneralAction.preset(preset).isValid) }
        let invalid: [GeneralAction] = [
            .application("relative.app"), .application("/tmp/code.sh"), .sequence([]),
            .sequence(Array(repeating: sample.steps[0], count: 13)),
            .sequence([.init(shortcut: GeneralPreset.copy.shortcut, delayMS: -1)]),
            .sequence([.init(shortcut: GeneralPreset.copy.shortcut, delayMS: 2001)]),
            .shortcut(Shortcut(KeyStroke(65535))), .shortcut(Shortcut(KeyStroke(0, .maskAlphaShift))),
        ]
        for action in invalid {
            XCTAssertFalse(action.isValid)
            p.assignGeneral(action, to: .pad(.cross))
            XCTAssertEqual(p[.cross], .send)
        }
        p.assignGeneral(sample, to: .desktop(.mouse(0)))
        XCTAssertNil(p.generalBindings)
    }

    @MainActor func testLiveTestDoesNotStartVoiceOrExecuteActions() {
        var p = prefs
        p.assignGeneral(sample, to: .pad(.square))
        let service = Service(preferences: p, save: { _ in })
        service.testingGeneral = true
        service.button(.square, 1)
        let first = service.generalTest
        XCTAssertEqual(first?.steps, sample.steps)
        service.button(.square, 1)
        service.button(.square, 0)
        XCTAssertEqual(service.generalTest?.id, first?.id)
        service.button(.r2, 1)
        XCTAssertEqual(service.generalTest?.source, .pad(.r2))
        XCTAssertEqual(service.phase, .idle)
        service.button(.r2, 0)
        service.button(.l1, 1)
        XCTAssertEqual(service.generalTest?.title, "Profile wheel")
        service.button(.l1, 0)
        service.testingGeneral = false
        XCTAssertNil(service.generalTest)
        service.previewGeneral(.pad(.r2))
        XCTAssertNil(service.generalTest)
    }

    @MainActor func testSequenceRunsInOrderAndStopsOnFocusLossOrCancellation() async throws {
        var sent: [Shortcut] = []
        var focused = true
        let target = GeneralDestination(current: { focused }, send: { sent.append($0); return true })
        let job = GeneralExecution()
        var messages = [String]()
        job.perform(sample, in: target) { messages.append($0) }
        XCTAssertEqual(sent, [sample.shortcuts[0]])
        focused = false
        try await Task.sleep(for: .milliseconds(180))
        XCTAssertFalse(job.running)
        XCTAssertEqual(sent.count, 1)
        XCTAssertEqual(messages.count, 1)
        focused = true
        job.perform(sample, in: target) { _ in }
        job.cancel()
        try await Task.sleep(for: .milliseconds(180))
        XCTAssertEqual(sent.count, 2)
        sent = []
        job.perform(sample, in: target) { _ in }
        try await Task.sleep(for: .milliseconds(360))
        XCTAssertEqual(sent, sample.shortcuts)
        XCTAssertFalse(job.running)
    }

    func testExampleSequencesHaveNoImplicitSubmission() {
        for sample in GeneralTemplate.allCases {
            XCTAssertTrue(GeneralAction.sequence(sample.steps).isValid)
            XCTAssertFalse(sample.steps.contains { $0.shortcut.code == kVK_Return })
        }
        XCTAssertEqual(GeneralTemplate.copyAddress.steps.map { $0.shortcut.title }, ["⌘L", "⌘C", "Esc"])
        XCTAssertEqual(GeneralTemplate.codeShortcuts.steps.map { $0.shortcut.title }, ["⌘K", "⌘S"])
    }

    func testRestoringAFunctionKeyReleasesItWithoutChangingOtherKeys() {
        var p = prefs
        let key = ChatInput.desktop(.key(f8))
        p.setGeneralModifiers([], for: f8)
        p.applyGeneral(.custom(.preset(.spotlight)), to: key)
        XCTAssertEqual(p.testEvent(for: key).steps.first?.shortcut, GeneralPreset.spotlight.shortcut)
        p.applyGeneral(.standard(.none), to: key)
        XCTAssertTrue(p.testEvent(for: key).steps.isEmpty)
        XCTAssertFalse(p.hasDesktopInputs)
        XCTAssertEqual(p.generalLabel(for: key), "System default")
        XCTAssertTrue(p.generalTestSources.contains(key))
        XCTAssertEqual(p[.r2], .talk)
    }

    func testSearchMatchesCustomKeyPresetAndMultipleSteps() {
        var p = prefs
        p.assignGeneral(.preset(.spotlight), to: .pad(.square))
        p.assignGeneral(sample, to: .pad(.r1))
        let map = ChatKeymap()
        XCTAssertTrue(map.matches("spotlight", key: .square, prefs: p))
        XCTAssertTrue(map.matches("system", key: .square, prefs: p))
        XCTAssertTrue(map.matches("cmd+c", key: .r1, prefs: p))
        XCTAssertTrue(map.matches("macro", key: .r1, prefs: p))
    }
}
