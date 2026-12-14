import AppKit
import XCTest
@testable import SenseControl

final class AppleMusicControlsTests: XCTestCase {
    func testNativeCommandsCoverEveryPlaybackAction() throws {
        let commands: [PadAction: String] = [
            .musicPlayPause: "Space", .musicPrevious: "Left", .musicNext: "Right",
            .musicVolumeUp: "Cmd+Up", .musicVolumeDown: "Cmd+Down",
            .musicSeekBack: "Option+Cmd+Left", .musicSeekForward: "Option+Cmd+Right",
            .musicStop: "Cmd+.", .musicQueue: "Option+Cmd+U", .musicNowPlaying: "Cmd+L",
            .musicMiniPlayer: "Shift+Cmd+M", .musicVisualizer: "Cmd+T", .musicSearch: "Cmd+F",
        ]
        for action in PadAction.allCases {
            if let binding = commands[action] {
                XCTAssertEqual(action.musicShortcut, try XCTUnwrap(Shortcut(accelerator: binding)))
                XCTAssertTrue(ApplicationProfile.appleMusic.accepts(action))
                XCTAssertFalse(action.usesShortcut)
            } else {
                XCTAssertNil(action.musicShortcut)
                if action.isMusic { XCTAssertEqual(action, .musicOpen) }
            }
        }
    }

    func testNoPostingAfterFocusChangesOrForNonMusicActions() {
        var deliveries: [Shortcut] = []
        func deliver(_ action: PadAction, current: pid_t? = 21) -> Bool {
            AppleMusic.send(action, to: 21, current: { current }) { key, pid in
                XCTAssertEqual(pid, 21)
                deliveries.append(Shortcut(key))
                return true
            }
        }
        XCTAssertFalse(deliver(.musicPlayPause, current: 42))
        XCTAssertFalse(deliver(.musicNext, current: nil))
        for action in [PadAction.talk, .send, .meetMic, .musicOpen, .none] { XCTAssertFalse(deliver(action)) }
        XCTAssertTrue(deliver(.musicPlayPause))
        XCTAssertEqual(deliveries, [Shortcut(KeyStroke(49))])
    }

    func testEditingAndSecureFieldsBlockPlayback() {
        for role in ["AXTextField", "AXTextArea", "AXComboBox", "AXSheet", "AXMenu"] {
            XCTAssertTrue(AppleMusic.blocksControls(role: role, subrole: nil, writable: false, editable: false))
        }
        for subrole in ["AXSearchField", "AXSecureTextField"] {
            XCTAssertTrue(AppleMusic.blocksControls(role: "AXGroup", subrole: subrole, writable: false, editable: false))
        }
        XCTAssertTrue(AppleMusic.blocksControls(role: "AXGroup", subrole: nil, writable: true, editable: false))
        XCTAssertTrue(AppleMusic.blocksControls(role: "AXGroup", subrole: nil, writable: false, editable: true))
        XCTAssertFalse(AppleMusic.blocksControls(role: "AXTable", subrole: nil, writable: false, editable: false))
    }

    func testMappingSearchFindsNativeShortcutsAndTransportAliases() {
        var prefs = Preferences()
        prefs.controlSelection = .appleMusic
        let lookup = ChatKeymap()
        XCTAssertTrue(lookup.matches("Space", key: .cross, prefs: prefs))
        XCTAssertTrue(lookup.matches("fast forward", key: .r2, prefs: prefs))
        XCTAssertTrue(lookup.matches("⌘↑", key: .up, prefs: prefs))
        XCTAssertTrue(lookup.matches("Option+Cmd+U", key: .square, prefs: prefs))
        XCTAssertFalse(lookup.matches("dictate", key: .r2, prefs: prefs))
        XCTAssertFalse(lookup.matches("send", key: .cross, prefs: prefs))
        prefs.controlSelection = .googleMeet
        XCTAssertFalse(lookup.matches("fast forward", key: .r2, prefs: prefs))
    }
}
