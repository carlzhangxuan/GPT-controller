import AppKit

struct QuestionMapping: Codable, Equatable {
    var fields: [String]
    var markers: [String]
    var actions: [String]

    func validate() throws {
        let all = fields + markers + actions
        let forbidden = [
            "approve", "allow", "deny", "accept", "dismiss", "skip", "cancel", "delete", "steer", "run",
            "confirm",
        ]
        guard !fields.isEmpty, !markers.isEmpty, !actions.isEmpty, all.count <= 80,
            all.allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.count < 120 }),
            Set(all.map { $0.lowercased() }).count == all.count,
            !actions.contains(where: { label in forbidden.contains(where: { label.lowercased().contains($0) }) })
        else { throw MappingProfile.Invalid(reason: "Check the question card fields, markers and actions.") }
    }
}

extension ChatControls {
    struct QuestionCard {
        var field: Control?
        var action: Control?
    }

    // Question cards and the normal draft can coexist. Match the answer and its
    // local footer, never a generic Send or Continue elsewhere in the window.
    var question: QuestionCard? {
        let q = profile.questions
        let inputs = fields.filter { $0.enabled && ($0.node == answerField || $0.matches(q.fields)) }
        let markers = buttons.filter { $0.matchesCardLabel(q.markers) }
        let actions = buttons.filter { $0.matchesCardLabel(q.actions) }
        let ordinary = profile.fields.identifiers + profile.fields.labels
        let mics = buttons.filter { $0.matches(profile.dictationLabels["start"] ?? []) }
        let composer = editor
        func ordinaryField(_ field: Control) -> Bool {
            field.matches(ordinary) || (field.node == composer?.node && !inputs.contains { $0.node == field.node })
        }
        let focusedField = fields.first { $0.node == focused && $0.enabled && !ordinaryField($0) }

        func sameFooter(_ a: Control, _ b: Control) -> Bool {
            if let x = a.frame, let y = b.frame {
                return abs(x.midY - y.midY) <= 24 && abs(x.midX - y.midX) < 850
            }
            return a.grouped(with: b, sameLine: true)
        }
        func byField(_ field: Control, _ action: Control) -> Bool {
            if let f = field.frame, let b = action.frame {
                return b.midY >= f.minY - 8 && b.midY <= f.maxY + 104 && b.midX >= f.minX - 20
                    && b.midX <= f.maxX + 200
            }
            return field.grouped(with: action, sameLine: false)
        }

        let candidates = actions.compactMap { button -> QuestionCard? in
            let named = inputs.filter { byField($0, button) }
            let marker = markers.contains { sameFooter($0, button) }
            let namedField = named.first { $0.node == focused } ?? (named.count == 1 ? named.first : nil)
            let active = focusedField.flatMap { byField($0, button) ? $0 : nil }
            let normalSend =
                mics.contains { sameFooter($0, button) }
                && fields.contains { ordinaryField($0) && byField($0, button) }
            guard !normalSend && (namedField != nil || marker) else { return nil }
            let adjacent = fields.filter { $0.enabled && !ordinaryField($0) && byField($0, button) }
            let field = namedField ?? active ?? (adjacent.count == 1 ? adjacent.first : nil)
            return QuestionCard(field: field, action: button)
        }
        if candidates.count == 1 { return candidates[0] }
        if candidates.count > 1 {
            let active = candidates.filter { $0.field != nil && $0.field?.node == focused }
            return active.count == 1 ? active[0] : QuestionCard()
        }
        if let input = inputs.first(where: { $0.node == focused }) ?? (inputs.count == 1 ? inputs.first : nil) {
            return QuestionCard(field: input)
        }
        // Some cards replace Skip with Submit when a free-form answer is entered.
        let nearMarker = fields.filter { field in
            field.enabled && !ordinaryField(field) && markers.contains { byField(field, $0) }
        }
        if let active = nearMarker.first(where: { $0.node == focused })
            ?? (nearMarker.count == 1 ? nearMarker.first : nil)
        {
            return QuestionCard(field: active)
        }
        return nil
    }
}

extension ChatControls.Control {
    func matchesCardLabel(_ labels: [String]) -> Bool {
        // Shortcut hints may be part of the AX button title, e.g. "Submit ⏎".
        let trim = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "⏎↩︎↵⌘"))
        return names.contains { name in
            let title = name.trimmingCharacters(in: trim)
            return !title.isEmpty && labels.contains { $0.caseInsensitiveCompare(title) == .orderedSame }
        }
    }
}
