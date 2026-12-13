import Carbon.HIToolbox
import ControllerCore
import XCTest

@testable import SenseControl

final class ModelControlsTests: XCTestCase {
    private final class Window: PickerWindow {
        var valid = true
        var preferFullList = true
        var listAvailable = true
        var canConfirm = true
        var canOpen = true
        var events = [String]()
        var jobs = [() -> Void]()
        func open(_ picker: PadAction) -> Bool {
            events.append(picker.rawValue)
            return canOpen
        }
        func move(_ key: Int) -> Bool {
            events.append(Shortcut.names[CGKeyCode(key)]!)
            return true
        }
        func revealModelList() -> Bool {
            events.append("list")
            return listAvailable
        }
        func confirm() -> Bool {
            events.append("confirm")
            return canConfirm
        }
        func dismiss() { events.append("dismiss") }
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
        for (key, action, code, picker) in directions {
            XCTAssertEqual(prefs[key], action)
            XCTAssertEqual(ChatKeymap().shortcut(action, prefs), Shortcut(KeyStroke(code)))
            XCTAssertEqual(ModelDirection(key)?.picker, picker)
            XCTAssertEqual(ModelDirection(key)?.code, code)
        }
        XCTAssertNil(ModelDirection(.l2))
        XCTAssertNil(ModelDirection(.cross))
        XCTAssertTrue(ChatKeymap().matches("effort", key: .l2, prefs: prefs))
        XCTAssertTrue(ChatKeymap().matches("pointer", key: .l2, prefs: prefs))
    }

    func testAPlainDirectionDoesNotStartPickerAndRepeatedEdgesKeepOrder() {
        let target = Window()
        let session = target.make()
        session.navigate(ModelDirection(.up)!, modifier: false)
        XCTAssertTrue(target.events.isEmpty)
        session.navigate(ModelDirection(.down)!, modifier: true)
        session.navigate(ModelDirection(.up)!, modifier: true)
        session.navigate(ModelDirection(.down)!, modifier: false)
        session.confirm()
        session.confirm()
        target.flush()
        XCTAssertEqual(target.events, ["effortPicker", "list", "↓", "↑", "↓", "confirm"])
        XCTAssertFalse(session.ownsSelection)
    }

    func testLeftAndRightAdjustAndSwitchingAxisDoesNotRepeatShortcut() {
        let target = Window()
        let session = target.make()
        for key in [PadKey.left, .right, .up, .down, .right] {
            session.navigate(ModelDirection(key)!, modifier: true)
        }
        target.flush()
        XCTAssertEqual(
            target.events, ["effortPicker", "←", "→", "list", "↑", "↓", "dismiss", "effortPicker", "→"])
        session.cancel(dismiss: true)
        XCTAssertEqual(target.events.last, "dismiss")
    }

    func testRecentModelsFallbackAndExplicitModelShortcut() {
        let target = Window()
        target.listAvailable = false
        let session = target.make()
        session.navigate(ModelDirection(.down)!, modifier: true)
        target.flush()
        XCTAssertEqual(target.events, ["effortPicker", "list", "dismiss", "modelPicker", "↓"])
        session.cancel()
        target.events = []
        target.preferFullList = false
        session.navigate(ModelDirection(.up)!, modifier: true)
        target.flush()
        XCTAssertEqual(target.events, ["modelPicker", "↑"])
    }

    func testNoDelayedArrowsOrConfirmationAfterFocusLossOrCancellation() {
        for loseFocus in [true, false] {
            let target = Window()
            let session = target.make()
            session.navigate(ModelDirection(.up)!, modifier: true)
            session.confirm()
            if loseFocus { target.valid = false } else { session.cancel() }
            target.flush()
            XCTAssertEqual(target.events, ["effortPicker"])
            XCTAssertFalse(session.ownsSelection)
        }
    }

    func testFailedConfirmationDoesNotFallBackToSend() {
        let target = Window()
        target.canConfirm = false
        let session = target.make()
        session.navigate(ModelDirection(.up)!, modifier: true)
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
        session.navigate(ModelDirection(.left)!, modifier: true)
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
