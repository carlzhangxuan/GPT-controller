import AppKit

// Electron can report the entire web area as the focused element. Search
// the local ancestry of the composer first, before walking a long thread.
// A hit is only a search hint. It can never be used as a click location.
extension ChatControls {
    static func scan(
        profile: MappingProfile, queue: Bool, window: Node, focus: Node?, answer: Node?,
        hint: (Int) -> Node?, attribute: (Node, String) -> Any?, frame: (Node) -> CGRect?,
        expired: () -> Bool
    ) -> Self {
        var result = Self(profile: profile, focused: focus, answerField: answer)
        let fields = profile.fields
        let cardLabels = queue ? [] : profile.questions.markers + profile.questions.actions
        let micLabels = profile.dictationLabels["start"] ?? []
        let queueLabels = profile.steering.steerLabels + profile.steering.rowLabels
        let labels = micLabels + (queue ? queueLabels : cardLabels + (fields.sendLabels ?? []))
        var visited = Set<Node>()
        var done: Bool { visited.count >= 600 || expired() }
        func read(_ node: Node, _ key: String) -> String? { attribute(node, key) as? String }
        if let focus {
            result.blockedFocus = ["AXSearchField", "AXSecureTextField"].contains(read(focus, kAXSubroleAttribute))
                || ["AXDialog", "AXSheet", "AXMenu", "AXMenuItem"].contains(read(focus, kAXRoleAttribute))
        }
        func visit(_ node: Node, _ path: [Node]) {
            guard !done, path.count < 42, visited.insert(node).inserted else { return }
            let role = read(node, kAXRoleAttribute)
            func strings(_ keys: [String]) -> [String] { keys.compactMap { read(node, $0) } }
            if role == kAXButtonRole || role == "AXMenuButton" || role == kAXPopUpButtonRole {
                var item = Control(node: node, names: buttonNames(node, attribute: attribute))
                guard item.matchesCardLabel(labels), attribute(node, "AXHidden") as? Bool != true else { return }
                item.ancestors = path
                item.frame = frame(node)
                item.enabled = attribute(node, kAXEnabledAttribute) as? Bool != false
                item.help = read(node, kAXHelpAttribute) ?? ""
                result.buttons.append(item)
                return
            }
            if role == kAXStaticTextRole || role == kAXImageRole || role == "AXLink" || role == "AXMenu"
                || role == "AXApplication" || (role == kAXWindowRole && node != window) { return }
            // A contenteditable may be a group with a DOM id but no AXEditable.
            let group = role == kAXGroupRole
            let id = group ? read(node, "AXDOMIdentifier") : nil
            let knownGroup = id.map { fields.identifiers.contains($0) } == true
            if role == kAXTextAreaRole || role == kAXTextFieldRole
                || (group && (knownGroup || attribute(node, "AXEditable") as? Bool == true))
            {
                let subrole = read(node, kAXSubroleAttribute)
                guard subrole != "AXSecureTextField", subrole != "AXSearchField",
                    attribute(node, "AXHidden") as? Bool != true else { return }
                let titles = strings([
                    "AXDOMIdentifier", kAXIdentifierAttribute, kAXPlaceholderValueAttribute,
                    kAXDescriptionAttribute, kAXTitleAttribute,
                ])
                result.fields.append(Control(
                    node: node, names: titles, enabled: attribute(node, kAXEnabledAttribute) as? Bool != false,
                    ancestors: path, frame: frame(node), multiline: role != kAXTextFieldRole))
                return
            }
            guard let children = attribute(node, kAXChildrenAttribute) as? [Node] else { return }
            for child in children.reversed().prefix(120) {
                visit(child, path + [node])
                if done { break }
            }
        }

        // Prove each anchor belongs to this exact window. Stop before the
        // web root so an unfocused sidebar cannot use up the entire budget.
        func branch(_ seed: Node) -> [Node] {
            var current = seed
            var local = [Node]()
            let owner = attribute(seed, kAXWindowAttribute) as? Node
            if let owner, owner != window { return [] }
            var reachedDocument = false
            for _ in 0..<45 {
                if current == window { return local }
                guard !done else { break }
                if !reachedDocument {
                    let role = read(current, kAXRoleAttribute)
                    if role == kAXWindowRole || role == kAXApplicationRole { return [] }
                    reachedDocument = role == "AXWebArea" || role == kAXScrollAreaRole
                    if owner != nil && (reachedDocument || local.count >= 10) { return local }
                    if !reachedDocument { local.append(current) }
                }
                guard let parent = attribute(current, kAXParentAttribute) as? Node, parent != current else { break }
                current = parent
            }
            return []
        }
        var branches = [[Node]]()
        var seen = Set<Node>()
        func add(_ seed: Node?) {
            guard !done, let seed, !visited.contains(seed), seen.insert(seed).inserted else { return }
            let chain = branch(seed)
            guard !chain.isEmpty else { return }
            branches.append(chain)
            visit(seed, Array(chain.dropFirst().reversed()))
        }
        func hasTarget() -> Bool { queue ? result.queuedAction != nil : result.question?.action != nil }
        add(answer)
        add(focus)
        // Avoid paying for hit tests when the focused editor already
        // supplies the local branch. Search that branch first.
        if result.fields.isEmpty || queue {
            for i in 0..<3 {
                if done || hasTarget() { break }
                add(hint(i))
                if !queue && result.editor != nil { break }
            }
        }
        for level in 1..<10 {
            if done { break }
            for chain in branches where level < chain.count {
                visit(chain[level], Array(chain.dropFirst(level + 1).reversed()))
            }
            if hasTarget() { break }
        }
        if !done && !hasTarget() {
            visit(window, [])
        }
        result.truncated = done
        return result
    }

    // Do not treat a tooltip on a different, explicitly named button as
    // Steer. Only use the short caption of an otherwise unnamed button.
    static func buttonNames(_ node: Node, attribute: (Node, String) -> Any?) -> [String] {
        let names = [kAXDescriptionAttribute, kAXTitleAttribute].compactMap {
            (attribute(node, $0) as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        }.filter { !$0.isEmpty }
        if !names.isEmpty { return names }
        var current = node
        for _ in 0..<3 {
            guard let children = attribute(current, kAXChildrenAttribute) as? [Node],
                !children.isEmpty else { break }
            guard children.count <= 4 else { return [] }
            let candidates = children.filter { attribute($0, kAXRoleAttribute) as? String != kAXImageRole }
            guard !candidates.isEmpty else { break }
            guard candidates.count == 1, let child = candidates.first else { return [] }
            let role = attribute(child, kAXRoleAttribute) as? String
            if role == kAXStaticTextRole, let title = attribute(child, kAXValueAttribute) as? String,
                !title.isEmpty { return title.count <= 120 ? [title] : [] }
            guard role == kAXGroupRole else { break }
            current = child
        }
        return [attribute(node, kAXHelpAttribute) as? String].compactMap { $0 }
    }
}
