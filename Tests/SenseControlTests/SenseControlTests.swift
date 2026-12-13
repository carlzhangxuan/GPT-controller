import AppKit
import Carbon.HIToolbox
import GameController
import XCTest

@testable import SenseControl

final class SenseControlTests: XCTestCase {
    func testDefaultsAndPersistenceRoundTrip() throws {
        var p = Preferences()
        XCTAssertTrue(p.offline)
        XCTAssertEqual(p.language, "en-US")
        XCTAssertEqual(p[.r2], .talk)
        XCTAssertEqual(p[.cross], .send)
        XCTAssertEqual(p[.circle], .cancel)
        XCTAssertEqual(p[.l2], .pointer)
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
    func testLanguageNamesAndFallback() {
        XCTAssertEqual(Dictation.displayName("en-US"), "English (US)")
        XCTAssertEqual(Dictation.displayName("zh-CN"), "Mandarin (Simplified)")
        XCTAssertFalse(Dictation.displayName("es-ES").isEmpty)
    }
    func testOnlyEnabledTargetsReceiveInput() {
        var p = Preferences()
        XCTAssertFalse(p.permits(nil))
        XCTAssertFalse(p.permits("com.apple.Terminal"))
        XCTAssertFalse(p.permits("com.openai.codex.other"))
        XCTAssertTrue(p.permits(Preferences.classicApp))
        XCTAssertTrue(p.permits(Preferences.mainApp))
        p.allowBoth = false
        XCTAssertFalse(p.permits(Preferences.classicApp))
        p.openApp = Preferences.classicApp
        XCTAssertFalse(p.permits(Preferences.mainApp))
        p.enabled = false
        XCTAssertFalse(p.permits(Preferences.classicApp))
    }
    func testTriggerHysteresisAndReleaseAfterRemapping() {
        var tracker = PressTracker()
        var p = Preferences()
        let samples: [Float] = [0, 0.2, 0.37, 0.4, 0.7, 1, 0.31, 0.22, 0.4, 0.27, 0.14, 0.03, 0]
        let events = samples.compactMap { tracker.change(.r2, value: $0, prefs: p) }
        XCTAssertEqual(events.map { $0.1 }, [true, false])
        XCTAssertTrue(tracker.held.isEmpty)
        XCTAssertEqual(tracker.change(.r2, value: 1, prefs: p)?.0, .talk)
        p[.r2] = .send
        XCTAssertEqual(tracker.change(.r2, value: 0, prefs: p)?.0, .talk)
    }
    func testOnlyPhysicalDownEdgesSend() {
        var tracker = PressTracker()
        let events = [Float](arrayLiteral: 1, 1, 1, 1, 0, 0, 1, 0).compactMap {
            tracker.change(.cross, value: $0, prefs: Preferences())
        }
        XCTAssertEqual(events.filter { $0.0 == .send && $0.1 }.count, 2)
    }
    func testVoiceOwnershipReleaseCancelAndStaleCallbacks() throws {
        var gate = VoiceGate()
        let first = try XCTUnwrap(gate.start(.r2))
        XCTAssertNil(gate.start(.square))
        XCTAssertFalse(gate.allowSend(now: 1))
        XCTAssertFalse(gate.release(.square))
        XCTAssertEqual(gate.phase, .listening)
        XCTAssertTrue(gate.release(.r2))
        XCTAssertEqual(gate.phase, .finishing)
        XCTAssertFalse(gate.release(.r2))
        XCTAssertFalse(gate.allowSend(now: 10))
        gate.reset()
        XCTAssertFalse(gate.active(first))
        let second = try XCTUnwrap(gate.start(nil))
        XCTAssertFalse(gate.active(first))
        XCTAssertTrue(gate.active(second))
        XCTAssertFalse(gate.release(.r2))
        XCTAssertTrue(gate.release(nil))
        gate.reset()
        XCTAssertFalse(gate.active(second))
    }
    func testPasteAndSendDebounce() {
        var gate = VoiceGate()
        gate.lockAfterPaste(now: 1)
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
        XCTAssertEqual(KeyStroke.stroke(.send, send: .enter)?.code, CGKeyCode(kVK_Return))
        XCTAssertEqual(KeyStroke.stroke(.send, send: .enter)?.modifiers, [])
        XCTAssertEqual(KeyStroke.stroke(.send, send: .command)?.modifiers, .maskCommand)
        XCTAssertEqual(KeyStroke.stroke(.send, send: .control)?.modifiers, .maskControl)
        XCTAssertEqual(KeyStroke.stroke(.lineBreak, send: .enter)?.modifiers, .maskShift)
        XCTAssertNil(KeyStroke.stroke(.talk, send: .enter))
        XCTAssertNil(KeyStroke.stroke(.click, send: .enter))
        XCTAssertNil(KeyStroke.stroke(.none, send: .enter))
    }
    func testClipboardRoundTripAndConcurrentCopy() throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let insertion = TextInsertion(board)
        let old = NSPasteboardItem()
        old.setString("original", forType: .string)
        old.setData(Data([0, 5, 10]), forType: .init("test.metadata"))
        XCTAssertTrue(board.writeObjects([old]))
        XCTAssertTrue(insertion.stage("检查中文 🎙"))
        XCTAssertEqual(board.string(forType: .string), "检查中文 🎙")
        insertion.restore()
        XCTAssertEqual(board.string(forType: .string), "original")
        XCTAssertEqual(board.data(forType: .init("test.metadata")), Data([0, 5, 10]))
        XCTAssertTrue(insertion.stage("临时"))
        board.clearContents()
        board.setString("new", forType: .string)
        insertion.restore()
        XCTAssertEqual(board.string(forType: .string), "new")
    }
    func testConcealedClipboardIsUntouched() {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let insertion = TextInsertion(board)
        let item = NSPasteboardItem()
        item.setData(Data(), forType: .init("org.nspasteboard.ConcealedType"))
        board.writeObjects([item])
        let before = board.changeCount
        XCTAssertFalse(insertion.stage("test"))
        XCTAssertEqual(before, board.changeCount)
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
