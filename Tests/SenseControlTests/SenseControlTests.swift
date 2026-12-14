import AppKit
import Carbon.HIToolbox
import GameController
import XCTest

@testable import ControllerCore
@testable import SenseControl

final class SenseControlTests: XCTestCase {
    func testDefaultsAndPersistenceRoundTrip() throws {
        var p = Preferences()
        XCTAssertTrue(p.canSummon)
        XCTAssertEqual(ChatKeymap().shortcut(.talk, p)?.text, "Cmd+Shift+D")
        XCTAssertEqual(p[.r2], .talk)
        XCTAssertEqual(p[.cross], .send)
        XCTAssertEqual(p[.circle], .cancel)
        XCTAssertEqual(p[.l2], .modelLayer)
        XCTAssertEqual(p[.r1], .click)
        XCTAssertEqual(p[.touch], .open)
        XCTAssertEqual(PadKey.allCases.count, 17)
        p[.r2] = .none
        p[.square] = .talk
        p.pointerSpeed = 700
        let restored = try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(p))
        XCTAssertEqual(restored, p)
        XCTAssertEqual(restored.key(.talk), "□")
        p.bindings = [:]
        XCTAssertEqual(p[.r2], .talk)
        XCTAssertEqual(p.pointerSpeed, 700)
    }
    func testLegacyMappingsSurviveTheNativeVoiceUpgrade() throws {
        let data = Data(
            #"{"enabled":true,"language":"en-US","offline":true,"sendKey":"Return","openApp":"com.openai.codex","allowBoth":true,"checkFocus":true,"pointerSpeed":750,"deadZone":0.19,"invertScroll":false,"bindings":{"r2":"delete","l3":"talk"}}"#
                .utf8)
        let p = try JSONDecoder().decode(Preferences.self, from: data)
        XCTAssertEqual(p[.l3], .talk)
        XCTAssertEqual(p[.r2], .delete)
        XCTAssertTrue(p.canSummon)
    }
    func testSwapVoiceKeyAndRestore() {
        var p = Preferences()
        p.moveDictation(to: .square)
        XCTAssertEqual(p[.r2], .steer)
        XCTAssertEqual(p[.square], .talk)
        XCTAssertEqual(p[.cross], .send)
        p.setShortcut(Shortcut(accelerator: "ctrl+alt+F"), for: .talk)
        XCTAssertEqual(ChatKeymap().shortcut(.talk, p)?.title, "⌃⌥F")
        p.restoreDefaults()
        XCTAssertEqual(p[.r2], .talk)
        XCTAssertEqual(ChatKeymap().shortcut(.talk, p)?.text, "Cmd+Shift+D")
    }
    func testKeymapSearch() {
        let p = Preferences()
        let map = ChatKeymap()
        for term in ["r2", "dictate", "VOICE", "mic", "speech", "Cmd+Shift+D", "⇧⌘D", "⌘⇧D"] {
            XCTAssertTrue(map.matches(term, key: .r2, prefs: p), term)
        }
        XCTAssertFalse(map.matches("Send", key: .r2, prefs: p))
        XCTAssertTrue(map.matches("Return", key: .cross, prefs: p))
        XCTAssertTrue(map.matches("Shift Return", key: .triangle, prefs: p))
        XCTAssertTrue(map.matches("Undo", key: .create, prefs: p))
    }
    func testKeyboardSettingsAndManualPriority() throws {
        let rows =
            #"[{"command":"composer.toggleDictation","key":"Control+Option+G"},{"command":"composer.submit","key":"Command+Enter"},{"command":"newThread","key":"CmdOrCtrl+Shift+N"},{"command":"composer.startVoiceMode","key":"Cmd+Shift+F"}]"#
        let map = ChatKeymap.parse(Data(rows.utf8))
        var p = Preferences()
        XCTAssertEqual(map.source(.talk, p), "Detected")
        XCTAssertEqual(map.shortcut(.talk, p)?.title, "⌃⌥G")
        XCTAssertEqual(map.shortcut(.send, p)?.title, "⌘Return")
        XCTAssertEqual(map.shortcut(.newChat, p)?.title, "⇧⌘N")
        p.setShortcut(Shortcut(accelerator: "Cmd+Shift+T"), for: .talk)
        XCTAssertEqual(map.shortcut(.talk, p)?.title, "⇧⌘T")
        XCTAssertEqual(map.source(.talk, p), "Custom")
        let restored = try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(p))
        XCTAssertEqual(restored, p)
        p.setShortcut(nil, for: .talk)
        XCTAssertEqual(map.shortcut(.talk, p)?.title, "⌃⌥G")
    }
    func testDisabledAndInvalidDictationShortcuts() {
        let p = Preferences()
        for raw in ["null", #""Cmd+Return""#, #""D""#, #""Unknown+V""#] {
            let json = #"[{"command":"composer.toggleDictation","key":\#(raw)}]"#
            let map = ChatKeymap.parse(Data(json.utf8))
            XCTAssertNil(map.shortcut(.talk, p))
            XCTAssertEqual(map.source(.talk, p), "Unavailable")
        }
        XCTAssertTrue(ChatKeymap.parse(Data("bad".utf8)).readError)
    }
    func testOnlyEnabledTargetsReceiveInput() {
        var p = Preferences()
        XCTAssertFalse(p.permits(nil))
        XCTAssertFalse(p.permits("com.apple.Terminal"))
        XCTAssertFalse(p.permits("com.openai.codex.other"))
        XCTAssertTrue(p.permits(p.profile.classicBundle))
        XCTAssertTrue(p.permits(p.profile.primaryBundle))
        p.allowBoth = false
        XCTAssertFalse(p.permits(p.profile.classicBundle))
        p.openApp = p.profile.classicBundle
        XCTAssertFalse(p.permits(p.profile.primaryBundle))
        p.enabled = false
        XCTAssertFalse(p.permits(p.profile.classicBundle))
    }
    func testTriggerHysteresisAndReleaseAfterRemapping() {
        var tracker = PressTracker<PadAction>()
        var p = Preferences()
        let samples: [Float] = [0, 0.2, 0.37, 0.4, 0.7, 1, 0.31, 0.22, 0.4, 0.27, 0.14, 0.03, 0]
        let events = samples.compactMap { tracker.change(.r2, value: $0, binding: p[.r2]) }
        XCTAssertEqual(events.map { $0.1 }, [true, false])
        XCTAssertTrue(tracker.held.isEmpty)
        XCTAssertEqual(tracker.change(.r2, value: 1, binding: p[.r2])?.0, .talk)
        p[.r2] = .send
        XCTAssertEqual(tracker.change(.r2, value: 0, binding: p[.r2])?.0, .talk)
    }
    func testOnlyPhysicalDownEdgesSend() {
        var tracker = PressTracker<PadAction>()
        let events = [Float](arrayLiteral: 1, 1, 1, 1, 0, 0, 1, 0).compactMap {
            tracker.change(.cross, value: $0, binding: Preferences()[.cross])
        }
        XCTAssertEqual(events.filter { $0.0 == .send && $0.1 }.count, 2)
    }
    func testVoiceOwnershipReleaseCancelAndStaleCallbacks() throws {
        var gate = VoiceGate()
        let first = try XCTUnwrap(gate.start(.r2))
        XCTAssertNil(gate.start(.square))
        XCTAssertFalse(gate.allowSend(now: 1))
        XCTAssertTrue(gate.didBegin(first))
        XCTAssertFalse(gate.release(.square))
        XCTAssertEqual(gate.phase, .listening)
        XCTAssertTrue(gate.release(.r2))
        XCTAssertEqual(gate.phase, .finishing)
        XCTAssertFalse(gate.release(.r2))
        XCTAssertFalse(gate.allowSend(now: 10))
        gate.reset()
        XCTAssertFalse(gate.active(first))
        let second = try XCTUnwrap(gate.start(.r1))
        XCTAssertFalse(gate.active(first))
        XCTAssertTrue(gate.active(second))
        XCTAssertFalse(gate.release(.r2))
        XCTAssertTrue(gate.didBegin(second))
        XCTAssertTrue(gate.release(.r1))
        gate.reset()
        XCTAssertFalse(gate.active(second))
    }
    func testDictationAndSendDebounce() {
        var gate = VoiceGate()
        gate.lockAfterDictation(now: 1)
        XCTAssertFalse(gate.allowSend(now: 1.15))
        XCTAssertTrue(gate.allowSend(now: 1.6))
        XCTAssertFalse(gate.allowSend(now: 1.8))
        XCTAssertTrue(gate.allowSend(now: 2.3))
    }
    func testStickDeadZoneAndSpeedCap() {
        let small = Stick(x: 0.12, y: 0.08).velocity(deadZone: 0.19, speed: 900)
        XCTAssertEqual(small.x, 0)
        XCTAssertEqual(small.y, 0)
        let diagonal = Stick(x: 1, y: 1).velocity(deadZone: 0.2, speed: 950)
        XCTAssertEqual(hypot(diagonal.x, diagonal.y), 950, accuracy: 0.001)
        let down = Stick(x: 0, y: -1).velocity(deadZone: 0.2, speed: 1100)
        XCTAssertEqual(down.y, -1100, accuracy: 0.001)
        let slow = Stick(x: 0.4, y: 0).velocity(deadZone: 0.2, speed: 1000)
        XCTAssertTrue(slow.x > 0 && slow.x < 200)
    }
    func testKeyboardTranslation() {
        var p = Preferences()
        let map = ChatKeymap()
        XCTAssertEqual(map.shortcut(.send, p)?.code, CGKeyCode(kVK_Return))
        XCTAssertEqual(map.shortcut(.send, p)?.stroke.modifiers, [])
        p.sendKey = .command
        XCTAssertEqual(map.shortcut(.send, p)?.stroke.modifiers, .maskCommand)
        p.sendKey = .control
        XCTAssertEqual(map.shortcut(.send, p)?.stroke.modifiers, .maskControl)
        XCTAssertEqual(map.shortcut(.lineBreak, p)?.stroke.modifiers, .maskShift)
        XCTAssertNil(map.shortcut(.click, p))
        XCTAssertNil(map.shortcut(.none, p))
    }
    func testReleaseWhileLaunchingPreventsLateStart() throws {
        var gate = VoiceGate()
        let token = try XCTUnwrap(gate.start(.r2))
        XCTAssertEqual(gate.phase, .opening)
        XCTAssertFalse(gate.release(.r2))
        XCTAssertFalse(gate.didBegin(token))
        XCTAssertEqual(gate.phase, .idle)
        let second = try XCTUnwrap(gate.start(.r2))
        XCTAssertFalse(gate.didBegin(token))
        XCTAssertTrue(gate.didBegin(second))
        XCTAssertTrue(gate.release(.r2))
        XCTAssertFalse(gate.release(.r2))
    }
    func testNeverPressSubmitOrVoiceChatWhenDictating() {
        for name in [
            "Finish dictation and send", "Transcribe and send", "Send", "Start Voice", "Stop",
            "Send dictated message", "Stop recording", "Cancel",
        ] {
            XCTAssertNil(DictationButton(label: name), name)
        }
        XCTAssertEqual(DictationButton(label: "Dictate"), .start)
        XCTAssertEqual(DictationButton(label: "Stop dictation"), .stop)
        XCTAssertEqual(DictationButton(label: "Cancel dictation"), .cancel)
    }
    func testReleaseAndCancelAreSeparateCommands() {
        let idle = DictationPlan(buttons: [.start], supportsShortcut: true)
        let recording = DictationPlan(buttons: [.stop, .cancel], supportsShortcut: true)
        let finishing = DictationPlan(buttons: [.processing], supportsShortcut: true)
        XCTAssertEqual(idle.begin, .press(.start))
        XCTAssertEqual(idle.end(cancel: false), .none)
        XCTAssertEqual(recording.begin, .none)
        XCTAssertEqual(recording.end(cancel: false), .press(.stop))
        XCTAssertEqual(recording.end(cancel: true), .press(.cancel))
        XCTAssertEqual(finishing.begin, .none)
        XCTAssertEqual(finishing.end(cancel: false), .none)
    }
    func testShortcutFallbackOnlyForSupportedApps() {
        let unknown = DictationPlan(buttons: [], supportsShortcut: false)
        XCTAssertEqual(unknown.begin, .unavailable)
        XCTAssertEqual(unknown.end(cancel: false), .unavailable)
        let modern = DictationPlan(buttons: [], supportsShortcut: true)
        XCTAssertEqual(modern.begin, .shortcut)
        XCTAssertEqual(modern.end(cancel: false), .shortcut)
        XCTAssertEqual(modern.end(cancel: true), .escape)
        XCTAssertEqual(MappingProfile.builtIn.shortcut(.talk)!.stroke.code, CGKeyCode(kVK_ANSI_D))
        XCTAssertEqual(MappingProfile.builtIn.shortcut(.talk)!.stroke.modifiers, [.maskCommand, .maskShift])
    }
    func testGameControllerButtonAndStickWiring() throws {
        let controller = GCController.withExtendedGamepad()
        let profile = try XCTUnwrap(controller.extendedGamepad)
        let hub = ControllerHub()
        var buttons = Set<PadKey>()
        var axes: [Bool: Stick] = [:]
        hub.onButton = { key, level in if level > 0.5 { buttons.insert(key) } }
        hub.onStick = { left, stick in axes[left] = stick }
        hub.attach(controller, profile)
        profile.buttonA.setValue(1)
        profile.buttonB.setValue(1)
        profile.buttonY.setValue(1)
        profile.buttonX.setValue(1)
        profile.rightTrigger.setValue(1)
        profile.leftTrigger.setValue(1)
        profile.leftThumbstick.setValueForXAxis(1, yAxis: 0)
        profile.rightThumbstick.setValueForXAxis(0, yAxis: -1)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
        XCTAssertEqual(buttons, [.cross, .circle, .square, .triangle, .r2, .l2])
        XCTAssertEqual(axes[true]?.x, 1)
        XCTAssertEqual(axes[false]?.y, -1)
        hub.detach()
        XCTAssertNil(profile.buttonA.valueChangedHandler)
        XCTAssertNil(profile.rightThumbstick.valueChangedHandler)
    }
}
