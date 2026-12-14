import AppKit
import Carbon.HIToolbox

// A sequence may move focus between controls (Tab, Find, …) but never follows
// another application. Re-check focus and secure input immediately before each chord.
struct GeneralDestination {
    let current: () -> Bool
    let send: (Shortcut) -> Bool

    static func accepts(_ app: NSRunningApplication) -> Bool {
        app.isActive && !app.isTerminated && app.processIdentifier != getpid()
            && AXIsProcessTrusted() && !IsSecureEventInputEnabled()
            && FocusTarget.acceptsInput(pid: app.processIdentifier, strict: false)
    }

    static func focused() -> Self? {
        guard let app = NSWorkspace.shared.frontmostApplication, accepts(app) else { return nil }
        return Self(current: {
            accepts(app) && NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier
        }, send: { key in
            guard let source = CGEventSource(stateID: .privateState),
                let down = CGEvent(keyboardEventSource: source, virtualKey: key.code, keyDown: true),
                let up = CGEvent(keyboardEventSource: source, virtualKey: key.code, keyDown: false)
            else { return false }
            // System actions such as Spotlight are handled before per-app routing.
            for event in [down, up] {
                event.flags = key.stroke.modifiers
                event.post(tap: .cgSessionEventTap)
            }
            return true
        })
    }
}

final class GeneralExecution {
    private let script = GeneralScriptRunner()
    private var pending: DispatchWorkItem?
    private var generation = 0
    var running: Bool { pending != nil || script.isRunning }

    func cancel() {
        generation &+= 1
        pending?.cancel()
        pending = nil
        if script.isRunning { script.cancel() }
    }

    func focusChanged() {
        if pending != nil { cancel() }
    }

    func perform(_ action: GeneralAction, in destination: GeneralDestination, feedback: @escaping (String) -> Void) {
        guard action.isValid, destination.current() else { return }
        guard !running else { feedback("Finish the current action first."); return }
        generation &+= 1
        let token = generation
        switch action {
        case .application(let path):
            let url = URL(fileURLWithPath: path)
            guard (try? url.resourceValues(forKeys: [.isApplicationKey]))?.isApplication == true else {
                feedback("App unavailable. Choose it again in Mapping.")
                return
            }
            NSWorkspace.shared.openApplication(at: url, configuration: .init()) { [weak self] _, error in
                DispatchQueue.main.async {
                    if error != nil && self?.generation == token { feedback("Could not open the selected app.") }
                }
            }
        case .script(let file):
            feedback("Running " + action.title)
            script.run(file) { [weak self] result in
                guard self?.generation == token else { return }
                switch result {
                case .failure(let error): feedback(error.localizedDescription)
                case .success: feedback("Finished " + action.title)
                }
            }
        default:
            run(action.steps[...], in: destination, token: token, feedback: feedback)
        }
    }

    private func run(_ steps: ArraySlice<GeneralStep>, in destination: GeneralDestination,
        token: Int, feedback: @escaping (String) -> Void) {
        guard let step = steps.first else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.generation == token else { return }
            self.pending = nil
            guard destination.current(), destination.send(step.shortcut) else {
                feedback("Shortcut stopped. Check focus and Accessibility.")
                return
            }
            if self.generation == token {
                self.run(steps.dropFirst(), in: destination, token: token, feedback: feedback)
            }
        }
        pending = work
        // Yield between consecutive shortcuts even when no explicit wait was chosen.
        if step.delayMS == 0 && steps.startIndex == 0 { work.perform() }
        else { DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(max(15, step.delayMS)), execute: work) }
    }
}
