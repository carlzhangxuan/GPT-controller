import Foundation

// A single explicit ChatGPT Send gesture. Retries only re-read controls before
// dispatch. A tap during teardown is scoped to the previously focused draft.
struct ChatSend<Node: Hashable> {
    let deadline: TimeInterval
    private let original: Node?
    private var questionRoute: Bool?
    private var field: Node?
    private var button: Node?
    private(set) var attempt = 0
    var deferred: Bool { original != nil }
    var retryDelay: TimeInterval { 0.12 }

    init(now: TimeInterval) {
        deadline = now + 2
        original = nil
    }

    init?(afterRelease now: TimeInterval, phase: VoicePhase, editor: Node?, question: Bool, hold: Int) {
        guard phase == .finishing, let editor, !question, hold == 0 else { return nil }
        original = editor
        deadline = now + 2
    }

    mutating func bind(_ controls: ChatControls<Node>, answeringQuestion: Bool = false) -> Bool {
        guard !controls.blockedFocus else { return false }
        let card = controls.question
        let question = answeringQuestion || card != nil
        let editor = question ? card?.field?.node : controls.editor?.node
        let action = question ? card?.action?.node : controls.draftSend?.node
        if let original, question || controls.focused != original || editor != original { return false }
        if let questionRoute, questionRoute != question { return false }
        if let field, editor != field { return false }
        if let button, field == nil && button != action { return false }
        // A Question may advance to a new step while retaining the same field.
        if question, let button, let action, button != action { return false }
        questionRoute = question
        field = editor
        button = button ?? action
        return true
    }

    func retry(at now: TimeInterval) -> Self? {
        guard attempt < 4, now + retryDelay < deadline else { return nil }
        var next = self
        next.attempt += 1
        return next
    }
}
