import Carbon.HIToolbox
import ControllerCore
import XCTest

@testable import SenseControl

final class ModelControlsTests: XCTestCase {
    private final class Window: PickerWindow {
        var valid = true
        var screen: ModelScreen?
        var expands = true
        func expandModels() -> Bool {
            events.append("expand")
            if expands { screen = .models }
            return true
        }
        var canConfirm = true
        var canOpen = true
        var events = [String]()
        var jobs = [() -> Void]()
        func open(_ picker: PadAction) -> Bool {
            events.append(picker.rawValue)
            screen = canOpen ? (picker == .modelPicker ? .models : .effort) : nil
            return canOpen
        }
        func move(_ key: Int) -> Bool {
            events.append(Shortcut.names[CGKeyCode(key)]!)
            return true
        }
        func confirm() -> Bool {
            events.append("confirm")
            return canConfirm
        }
        func dismiss() {
            screen = nil
            events.append("dismiss")
        }
        func make() -> ModelControls {
            ModelControls(window: self, status: { _ in }, later: { _, job in self.jobs.append(job) })
        }
        func flush() {
            while !jobs.isEmpty { jobs.removeFirst()() }
        }
    }

    func testDefaultDpadIsFourPlainMacArrowsAndModifierIsIndependent() {
        let prefs = Preferences()
        XCTAssertEqual(prefs[.l2], .modelLayer)
        let directions: [(PadKey, PadAction, Int, PadAction)] = [
            (.up, .up, kVK_UpArrow, .modelPicker), (.down, .down, kVK_DownArrow, .modelPicker),
            (.left, .left, kVK_LeftArrow, .effortPicker), (.right, .right, kVK_RightArrow, .effortPicker),
        ]
        for (key, action, code, _) in directions {
            XCTAssertEqual(prefs[key], action)
            XCTAssertEqual(ChatKeymap().shortcut(action, prefs), Shortcut(KeyStroke(code)))
            XCTAssertEqual(ModelDirection(key)?.code, code)
        }
        XCTAssertNil(ModelDirection(.l2))
        XCTAssertNil(ModelDirection(.cross))
        XCTAssertTrue(ChatKeymap().matches("effort", key: .l2, prefs: prefs))
        XCTAssertFalse(ChatKeymap().matches("pointer", key: .l2, prefs: prefs))
        XCTAssertTrue(ChatKeymap().matches("pointer", key: .l3, prefs: prefs))
        XCTAssertEqual(prefs[.l3], .pointer)
    }

    func testPressImmediatelyShowsEffortWithoutMoving() {
        let target = Window()
        let session = target.make()
        session.pressModifier()
        XCTAssertEqual(target.events, ["effortPicker"])
        session.pressModifier()
        target.flush()
        session.pressModifier()
        XCTAssertEqual(target.events, ["effortPicker"])
        XCTAssertTrue(session.ownsSelection)
    }

    func testOnlyFirstUpOpensListAndSubsequentKeysNavigate() {
        let target = Window()
        let session = target.make()
        session.pressModifier()
        for key in [PadKey.left, .right, .up, .down, .up, .right] { session.navigate(ModelDirection(key)!) }
        session.confirm()
        session.confirm()
        XCTAssertEqual(target.events, ["effortPicker"])
        target.flush()
        XCTAssertEqual(target.events, ["effortPicker", "←", "→", "expand", "↓", "↑", "→", "confirm"])
        XCTAssertFalse(session.ownsSelection)
    }

    func testStickAndPadInterleaveWhileEffortPanelOpens() {
        let target = Window()
        let session = target.make()
        session.pressModifier()
        session.moveStick(Stick(x: -0.8))
        session.moveStick(Stick(x: -1))
        session.navigate(ModelDirection(.right)!)
        session.moveStick(Stick(x: -0.4))
        session.moveStick(Stick(x: -0.7))
        session.moveStick(Stick(x: 0.1))
        session.moveStick(Stick(x: 1))
        target.flush()
        XCTAssertEqual(target.events, ["effortPicker", "←", "→", "→"])
    }

    func testStickNeedsCenterAndIgnoresDriftAndVerticalInput() {
        let target = Window()
        let session = target.make()
        session.pressModifier(stick: Stick(x: 1))
        target.flush()
        session.moveStick(Stick(x: 0.9))
        session.moveStick(Stick())
        session.moveStick(Stick(x: 0.45))
        session.moveStick(Stick(x: 0.62, y: 0.77))
        XCTAssertEqual(target.events, ["effortPicker"])
        session.moveStick(Stick(x: -0.9))
        XCTAssertEqual(target.events, ["effortPicker", "←"])
    }

    func testStickCannotLeakIntoModelListOrAfterCancel() {
        let target = Window()
        let session = target.make()
        session.pressModifier()
        session.navigate(ModelDirection(.up)!)
        session.moveStick(Stick(x: 1))
        target.flush()
        session.moveStick(Stick())
        session.moveStick(Stick(x: -1))
        session.navigate(ModelDirection(.down)!)
        session.confirm()
        target.flush()
        session.pressModifier()
        session.moveStick(Stick(x: 1))
        session.cancel()
        target.flush()
        XCTAssertEqual(target.events, ["effortPicker", "expand", "↓", "confirm", "effortPicker"])
    }

    func testDelayedMenu() {
        let target = Window()
        let session = target.make()
        session.pressModifier()
        target.screen = nil
        session.navigate(ModelDirection(.up)!)
        target.jobs.removeFirst()()
        XCTAssertEqual(target.events, ["effortPicker"])
        target.screen = .effort
        target.flush()
        XCTAssertEqual(target.events, ["effortPicker", "expand"])
    }

    func testNoMenuNeverMovesOrConfirms() {
        for canOpen in [true, false] {
            let target = Window()
            let session = target.make()
            target.canOpen = canOpen
            session.pressModifier()
            target.screen = nil
            session.navigate(ModelDirection(.up)!)
            session.confirm()
            target.flush()
            session.confirm()
            XCTAssertEqual(target.events, ["effortPicker"])
            XCTAssertTrue(session.ownsSelection)
        }
    }

    func testAlreadyClosedMenuCannotConfirmOrSend() {
        let target = Window()
        let session = target.make()
        session.pressModifier()
        target.flush()
        target.screen = nil
        session.confirm()
        XCTAssertEqual(target.events, ["effortPicker"])
        XCTAssertTrue(session.ownsSelection)
    }

    func testCancelAndWindowChangeDiscardPendingDirections() {
        for loseFocus in [true, false] {
            let target = Window()
            let session = target.make()
            session.pressModifier()
            session.navigate(ModelDirection(.up)!)
            session.confirm()
            if loseFocus { target.valid = false } else { session.cancel() }
            target.flush()
            XCTAssertEqual(target.events, ["effortPicker"])
            XCTAssertFalse(session.ownsSelection)
        }
    }

    func testDirectionsOutsideGestureDoNotOpen() {
        let target = Window()
        let session = target.make()
        session.navigate(ModelDirection(.up)!)
        XCTAssertTrue(target.events.isEmpty)
    }

    func testExplicitShortcutsRemainSeparateActions() {
        for picker in [PadAction.effortPicker, .modelPicker] {
            let target = Window()
            let session = target.make()
            session.select(picker)
            target.flush()
            session.cancel(dismiss: true)
            XCTAssertEqual(target.events, [picker.rawValue, "dismiss"])
        }
    }

    func testEffortAndFullListFromComposer() {
        var menu = ModelMenu<Int>()
        menu.observe(1, role: "AXSlider", labels: ["Power"], control: false)
        menu.observe(2, role: "AXMenuItem", labels: ["High GPT-6.3 Astra"], control: true)
        XCTAssertEqual(menu.screen, .effort)
        XCTAssertEqual(menu.modelSwitch, 2)
        var list = ModelMenu<Int>()
        list.observe(3, role: "AXStaticText", labels: ["Select model"], control: false)
        list.observe(4, role: "AXMenuItem", labels: ["GPT-6.3 Astra"], control: true)
        XCTAssertEqual(list.screen, .models)
        XCTAssertNil(list.modelSwitch)
    }

    func testSlowOrFailedExpansionCannotActivateEffortButtons() {
        let target = Window()
        let session = target.make()
        target.expands = false
        session.pressModifier()
        session.navigate(ModelDirection(.up)!)
        session.navigate(ModelDirection(.down)!)
        session.confirm()
        target.flush()
        XCTAssertEqual(target.events, ["effortPicker", "expand"])
        XCTAssertTrue(session.ownsSelection)
    }

    func testEffortNeverConfirmsAsModel() {
        let target = Window()
        let session = target.make()
        session.pressModifier()
        session.confirm()
        target.flush()
        XCTAssertEqual(target.events, ["effortPicker"])
    }

    func testFailedConfirmationDoesNotFallBackToSend() {
        let target = Window()
        target.canConfirm = false
        let session = target.make()
        session.pressModifier()
        session.navigate(ModelDirection(.up)!)
        session.confirm()
        target.flush()
        XCTAssertTrue(session.ownsSelection)
        XCTAssertEqual(target.events.last, "confirm")
        for role in ["AXTextArea", "AXTextField", "AXWebArea", "AXGroup"] {
            XCTAssertFalse(ChatPickerWindow.selectable(role: role, inMenu: true))
        }
        XCTAssertFalse(ChatPickerWindow.selectable(role: "AXButton", inMenu: false))
        XCTAssertTrue(ChatPickerWindow.selectable(role: "AXMenuItem", inMenu: false))
    }

    func testUnboundShortcutDoesNotMoveCursor() {
        let target = Window()
        target.canOpen = false
        let session = target.make()
        session.select(.effortPicker)
        target.flush()
        XCTAssertEqual(target.events, ["effortPicker"])
        XCTAssertFalse(session.ownsSelection)
    }

    func testOverridesAndConflictsAndMeetIsolation() {
        var prefs = Preferences()
        let defaultMap = ChatKeymap()
        XCTAssertEqual(defaultMap.pickerShortcut(.modelPicker, prefs)?.text, "Ctrl+Cmd+M")
        XCTAssertEqual(defaultMap.pickerShortcut(.effortPicker, prefs)?.text, "Ctrl+Shift+M")
        let map = ChatKeymap.parse(
            Data(
                #"[{"command":"composer.openModelPicker","key":"Cmd+Option+K"},{"command":"composer.openRecentModels","key":null}]"#
                    .utf8))
        XCTAssertEqual(map.pickerShortcut(.effortPicker, prefs)?.text, "Option+Cmd+K")
        XCTAssertNil(map.pickerShortcut(.modelPicker, prefs))
        for unsafe in ["Return", "Cmd+Return", "Esc", "K", "Cmd+Shift+D", "Ctrl+Cmd+M"] {
            prefs.setShortcut(Shortcut(accelerator: unsafe), for: .effortPicker)
            XCTAssertNil(defaultMap.pickerShortcut(.effortPicker, prefs), unsafe)
        }
        prefs.restoreDefaults()
        prefs.application = .googleMeet
        XCTAssertNil(defaultMap.pickerShortcut(.modelPicker, prefs))
        XCTAssertFalse(prefs.application.actions.contains(.modelLayer))
        XCTAssertEqual(prefs[.l2], .meetHoldCamera)
    }

    func testOldProfilesKeepExplicitPointerChoiceAndGetBothShortcuts() throws {
        var old = MappingProfile.builtIn
        old.buttons["l2"] = .pointer
        old.shortcuts["modelPicker"] = nil
        old.shortcuts["effortPicker"] = nil
        old.commands = old.commands.filter { !$0.value.isPicker }
        let loaded = try MappingProfile.decode(JSONEncoder().encode(old))
        XCTAssertEqual(loaded.buttons["l2"], .pointer)
        XCTAssertEqual(loaded.commands["composer.openRecentModels"], .modelPicker)
        XCTAssertEqual(loaded.shortcut(.effortPicker)?.text, "Ctrl+Shift+M")
        var prefs = Preferences()
        prefs.importedProfile = old
        XCTAssertEqual(prefs[.l2], .pointer)
        XCTAssertNoThrow(try prefs.exportActiveProfile())
        prefs[.r1] = .modelLayer
        XCTAssertEqual(prefs.key(.modelLayer), "R1")
    }
}
