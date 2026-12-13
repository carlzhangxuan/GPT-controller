import Foundation

// A probe describes the selected Chrome tab. It does not silently move
// controls or an active transcript from one meeting to another.
struct MeetLink: Equatable {
    private(set) var bound: MeetTabIdentity?
    private(set) var current: MeetReadiness?
    private(set) var issue: String?

    var changed: Bool {
        guard let bound, let current else { return false }
        return bound != current.identity
    }

    var captureTarget: MeetTabIdentity? {
        guard current?.stage == .ready, !changed, current?.identity == bound else { return nil }
        return bound
    }

    mutating func received(_ result: MeetReadiness) {
        issue = nil
        current = result
        if bound == nil { bound = result.identity }
    }

    mutating func lost(_ message: String) {
        current = nil
        issue = message
    }

    mutating func useSelected(_ candidate: MeetTabIdentity) -> Bool {
        guard changed, current?.identity == candidate else { return false }
        bound = candidate
        return true
    }

    var title: String {
        guard let current else { return issue == nil ? "Checking Chrome…" : "No verified Meet tab" }
        let code = current.identity.code
        if changed { return "Tab changed · \(code)" }
        switch current.stage {
        case .ready, .captionsOff, .captionsUnknown: return "\(code) · In call"
        case .preview: return "\(code) · Preview"
        case .unavailable: return "\(code) · Call unverified"
        }
    }

    var guidance: String {
        if let issue { return issue }
        if changed { return "Select the original tab or confirm this tab to switch." }
        switch current?.stage {
        case .preview: return "Join the call before capturing captions."
        case .captionsOff: return "Turn on captions (CC) in Google Meet."
        case .captionsUnknown: return "Can't verify CC. Show the captions panel in Meet."
        case .ready: return "Captions on · Language follows Meet."
        case .unavailable: return "Show the call toolbar with the Leave button in Meet."
        case nil: return "Select your meeting in Chrome."
        }
    }
}
