import CoreGraphics
import XCTest

@testable import SenseControl

final class GeneralPresetTests: XCTestCase {
    func testEveryPresetCanBeDisplayedAndStored() throws {
        let presets = GeneralPreset.allCases
        XCTAssertEqual(Set(presets.map(\.category)), Set(GeneralCategory.allCases))
        XCTAssertEqual(Set(presets.map(\.title)).count, presets.count)
        XCTAssertEqual(Set(presets.map { $0.shortcut.text }).count, presets.count)
        for preset in presets {
            let data = try JSONEncoder().encode(preset)
            XCTAssertEqual(try JSONDecoder().decode(GeneralPreset.self, from: data), preset)
            XCTAssertEqual(try JSONDecoder().decode(String.self, from: data), preset.id)
            XCTAssertFalse(preset.title.isEmpty)
            XCTAssertNotNil(Shortcut.names[preset.shortcut.code], preset.title)
            XCTAssertEqual(Shortcut(accelerator: preset.shortcut.text), preset.shortcut, preset.title)
        }
    }

    func testCommonMacShortcuts() {
        let chords: [GeneralPreset: String] = [
            .copy: "Cmd+C", .pasteMatchingStyle: "Cmd+Shift+Option+V", .redo: "Shift+Cmd+Z",
            .previousWord: "Option+Left", .lineEnd: "Cmd+Right", .documentStart: "Cmd+Up",
            .nextTab: "Control+Tab", .previousTab: "Shift+Control+Tab", .switchApp: "Cmd+Tab",
            .spotlight: "Cmd+Space", .missionControl: "Control+Up", .appWindows: "Control+Down",
            .previousDesktop: "Control+Left", .nextDesktop: "Control+Right",
            .screenshotArea: "Cmd+Shift+4", .screenshotTools: "Cmd+Shift+5",
            .copyScreen: "Ctrl+Cmd+Shift+3", .copySelection: "Ctrl+Cmd+Shift+4",
            .previousInput: "Ctrl+Space", .finderSearch: "Cmd+Option+Space",
            .downloadsFolder: "Option+Cmd+L", .documentsFolder: "Shift+Cmd+O",
            .addressBar: "Cmd+L", .reopenTab: "Cmd+Shift+T", .browserBack: "Cmd+[",
        ]
        for (preset, chord) in chords {
            XCTAssertEqual(preset.shortcut, Shortcut(accelerator: chord), preset.title)
        }
    }

    func testSelectionChordsExtendTheMatchingMotion() {
        let pairs: [(GeneralPreset, GeneralPreset)] = [
            (.previousWord, .selectPreviousWord), (.nextWord, .selectNextWord),
            (.lineStart, .selectLineStart), (.lineEnd, .selectLineEnd),
            (.documentStart, .selectDocumentStart), (.documentEnd, .selectDocumentEnd),
        ]
        for (motion, selection) in pairs {
            XCTAssertEqual(selection.category, .selection)
            XCTAssertEqual(motion.shortcut.code, selection.shortcut.code)
            XCTAssertEqual(motion.shortcut.stroke.modifiers.union(.maskShift), selection.shortcut.stroke.modifiers)
        }
    }

    func testTerminalPresetsOnlySendSingleControlChords() {
        for preset in GeneralPreset.allCases where preset.category == .terminal {
            XCTAssertEqual(preset.shortcut.stroke.modifiers, .maskControl)
            XCTAssertNotEqual(preset.shortcut, Shortcut(accelerator: "Return"))
        }
        XCTAssertEqual(GeneralPreset.interrupt.shortcut, Shortcut(accelerator: "Ctrl+C"))
        XCTAssertEqual(GeneralPreset.clearScreen.shortcut, Shortcut(accelerator: "Ctrl+L"))
        XCTAssertEqual(GeneralPreset.previousCommand.shortcut, Shortcut(accelerator: "Ctrl+P"))
        XCTAssertEqual(GeneralPreset.nextCommand.shortcut, Shortcut(accelerator: "Ctrl+N"))
        XCTAssertEqual(GeneralPreset.searchHistory.shortcut, Shortcut(accelerator: "Ctrl+R"))
    }
}
