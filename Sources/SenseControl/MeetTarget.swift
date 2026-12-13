import AppKit

// Immutable AX references are carried across actors only to compare identities.
// A room code alone would alias a second tab or a different Google account.
struct MeetTabIdentity: Equatable, @unchecked Sendable {
    let pid: pid_t
    let window: AXUIElement
    let document: AXUIElement
    let url: URL

    var code: String { url.lastPathComponent }

    func matches(_ expected: Self?) -> Bool {
        pid > 0 && MeetRoom<AXUIElement>.isRoom(url) && (expected == nil || expected == self)
    }
}

enum MeetControlFocus {
    case chrome, panel, other
    enum Route { case shortcut, press }

    init(frontmost: pid_t?, chrome: pid_t, chromeActive: Bool, sense: pid_t, panelVisible: Bool) {
        if frontmost == chrome && chromeActive {
            self = .chrome
        } else if frontmost == sense && panelVisible {
            self = .panel
        } else {
            self = .other
        }
    }

    // Cleanup may run after focus leaves both apps, but can only close a
    // device that this hold temporarily opened in the original selected tab.
    func route(from start: Self, keyboardSafe: Bool, restoring: Bool = false) -> Route? {
        guard start != .other, self != .other || restoring else { return nil }
        return self == .chrome && start == .chrome && keyboardSafe ? .shortcut : .press
    }
}
