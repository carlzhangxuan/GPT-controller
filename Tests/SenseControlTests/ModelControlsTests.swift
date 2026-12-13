import Carbon.HIToolbox
import ControllerCore
import XCTest

@testable import SenseControl

final class ModelControlsTests: XCTestCase {
    private final class Window: PickerWindow {
        var valid = true
        var menuVisible = false
        func openComposerMenu() -> Bool {
            events.append("composer")
            menuVisible = canOpen
            return canOpen
        }
        var canConfirm = true
        var canOpen = true
        var events = [String]()
        var jobs = [() -> Void]()
        func open(_ picker: PadAction) -> Bool {
            events.append(picker.rawValue)
            menuVisible = canOpen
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
            menuVisible = false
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

    func testPressImmediatelyRequestsComposerClickAndNoDirection() {
        let target = Window()
        let session = target.make()
        session.pressModifier()
        XCTAssertEqual(target.events, ["composer"])
        session.pressModifier()
        target.flush()
        session.pressModifier()
        XCTAssertEqual(target.events, ["composer"])
        XCTAssertTrue(session.ownsSelection)
    }

    func testQueuedDirectionsDoNotSwitchMenus() {
        let target = Window()
        let session = target.make()
        session.pressModifier()
        for key in [PadKey.left, .right, .up, .down] { session.navigate(ModelDirection(key)!) }
        session.confirm()
        session.confirm()
        XCTAssertEqual(target.events, ["composer"])
        target.flush()
        XCTAssertEqual(target.events, ["composer", "←", "→", "↑", "↓", "confirm"])
        XCTAssertFalse(session.ownsSelection)
    }

    func testDelayedMenu() {
        let target = Window()
        let session = target.make()
        session.pressModifier()
        target.menuVisible = false
        session.navigate(ModelDirection(.up)!)
        target.jobs.removeFirst()()
        XCTAssertEqual(target.events, ["composer"])
        target.menuVisible = true
        target.flush()
        XCTAssertEqual(target.events, ["composer", "↑"])
    }

    func testNoMenuNeverMovesOrConfirms() {
        for canOpen in [true, false] {
            let target = Window()
            let session = target.make()
            target.canOpen = canOpen
            session.pressModifier()
            target.menuVisible = false
            session.navigate(ModelDirection(.up)!)
            session.confirm()
            target.flush()
            session.confirm()
            XCTAssertEqual(target.events, ["composer"])
            XCTAssertTrue(session.ownsSelection)
        }
    }

    func testAlreadyClosedMenuCannotConfirmOrSend() {
        let target = Window()
        let session = target.make()
        session.pressModifier()
        target.flush()
        target.menuVisible = false
        session.confirm()
        XCTAssertEqual(target.events, ["composer"])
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
            XCTAssertEqual(target.events, ["composer"])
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

    func testModelNameAndStrengthBesideDictate() {
        var controls = ChatControls<Int>(profile: .builtIn)
        let mic = CGRect(x: 800, y: 800, width: 30, height: 30)
        let rect = CGRect(x: 600, y: 801, width: 105, height: 30)
        controls.buttons = [
            .init(node: 1, names: ["Dictate"], frame: mic),
            .init(node: 2, names: ["GPT-5.4 High"], frame: rect),
            .init(node: 3, names: ["GPT-5.4"], frame: rect.offsetBy(dx: 0, dy: -100)),
            .init(node: 4, names: ["Send"], frame: rect),
        ]
        XCTAssertEqual(controls.modelButton?.node, 2)
        controls.buttons.append(.init(node: 5, names: ["Select model"], frame: rect))
        XCTAssertNil(controls.modelButton)
        controls.buttons[1].enabled = false
        XCTAssertEqual(controls.modelButton?.node, 5)
    }

    func testModelButtonRequiresEditorOrMicAndExcludesUnrelatedActions() {
        var controls = ChatControls<Int>(profile: .builtIn)
        let rect = CGRect(x: 200, y: 200, width: 120, height: 28)
        controls.buttons = [.init(node: 1, names: ["GPT-5"], frame: rect)]
        XCTAssertNil(controls.modelButton)
        controls.fields = [
            .init(node: 2, names: ["Ask ChatGPT"], frame: CGRect(x: 100, y: 150, width: 500, height: 50))
        ]
        XCTAssertEqual(controls.modelButton?.node, 1)
        for name in ["Send", "Dictate", "Steer", "GPT-5 Send", "Select effort", "Auto"] {
            controls.buttons[0].names = [name]
            XCTAssertNil(controls.modelButton)
        }
    }

    func testFailedConfirmationDoesNotFallBackToSend() {
        let target = Window()
        target.canConfirm = false
        let session = target.make()
        session.pressModifier()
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
        XCTAssertEqual(prefs[.l2], .none)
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
