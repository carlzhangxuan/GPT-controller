import Foundation

struct MeetCaption: Equatable, Sendable {
    let id: String
    let speaker: String
    let text: String
}

struct MeetUtterance: Identifiable, Equatable, Sendable {
    let id: UUID
    let speaker: String
    let time: Date
    let text: String
}

/// One in-memory transcript per meeting. Each snapshot replaces the visible
/// captions, not the history. Only a continuously visible group can be revised.
struct MeetTranscript {
    private struct Source: Hashable {
        let id: String
        let speaker: String
    }

    private struct Window {
        let visible: String
        let prefix: String  // Beginning of a sentence that scrolled out of view.
        let count: Int
        let ids: [UUID]
    }

    private static let limit = 300
    private var active = [Source: Window]()
    private(set) var lines = [MeetUtterance]()

    mutating func ingest(_ snapshot: [MeetCaption], at time: Date) {
        var visible = Set<Source>()
        for caption in snapshot.suffix(Self.limit) {
            let text = caption.text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            guard !text.isEmpty else { continue }
            let speaker = caption.speaker.trimmingCharacters(in: .whitespacesAndNewlines)
            let source = Source(id: caption.id, speaker: speaker)
            visible.insert(source)
            let previous = active[source]
            guard previous?.visible != text else { continue }

            let ids = Set(previous?.ids ?? [])
            let old = lines.filter { ids.contains($0.id) }
            let (start, prefix) = Self.align(text, previous: previous, old: old)
            let parts = Self.sentences(prefix + text)
            let replaced = old.dropFirst(start)
            // A cumulative recognizer can still include sentences that have
            // aged out. Never reinsert them or reuse a retained row's ID.
            let expired: Int
            if let previous, start == 0, text.hasPrefix(previous.visible) {
                expired = max(0, previous.count - old.count)
            } else {
                expired = 0
            }
            var updated = [MeetUtterance]()
            for (i, part) in parts.dropFirst(expired).enumerated() {
                let prior = i < replaced.count ? old[start + i] : nil
                updated.append(MeetUtterance(id: prior?.id ?? UUID(), speaker: speaker,
                    time: prior?.time ?? time, text: part))
            }

            // Keep concurrent speakers in first-seen order, even if only one
            // participant's live caption changed during this poll.
            let indices = Dictionary(uniqueKeysWithValues: replaced.enumerated().map { ($1.id, $0) })
            lines = lines.compactMap { line in
                guard let i = indices[line.id] else { return line }
                return i < updated.count ? updated[i] : nil
            }
            lines.append(contentsOf: updated.dropFirst(replaced.count))
            if lines.count > Self.limit { lines.removeFirst(lines.count - Self.limit) }
            active[source] = Window(visible: text, prefix: prefix, count: parts.count,
                ids: updated.suffix(Self.limit).map(\.id))
        }
        active = active.filter { visible.contains($0.key) }
    }

    // Return the first row still visible and the beginning of its sentence.
    // Look for a complete sentence or a partial word-boundary overlap before
    // interpreting unrelated text as a revision of the last unfinished line.
    private static func align(_ text: String, previous: Window?, old: [MeetUtterance]) -> (Int, String) {
        guard let previous, let last = old.last else { return (0, "") }
        if text.hasPrefix(previous.visible) || previous.visible.hasPrefix(text) {
            return (0, previous.prefix)
        }
        for (index, line) in old.enumerated() where text.hasPrefix(line.text) {
            return (index, "")
        }
        if sameStart(previous.visible, text) { return (0, previous.prefix) }
        for (index, line) in old.enumerated() {
            let value = line.text
            for i in value.suffix(512).indices where i != value.startIndex {
                let before = value[value.index(before: i)]
                if before.isASCII && (before.isLetter || before.isNumber) { continue }
                let suffix = value[i...]
                guard suffix.count >= 2, text.hasPrefix(suffix) else { continue }
                return (index, String(value[..<i]))
            }
        }
        let finished = last.text.last.map { endings.contains($0) || closers.contains($0) } == true
        return (finished && !sameStart(last.text, text) ? old.count : old.count - 1, "")
    }

    private static func sameStart(_ a: String, _ b: String) -> Bool {
        let prefix = a.commonPrefix(with: b, options: .caseInsensitive)
        return prefix.count >= 3 || prefix.contains(" ") || (prefix.count >= 2 && prefix.first?.isASCII == false)
    }

    private static let endings = ".!?。！？…"
    private static let closers = "\"'”’」』）)]】"

    private static func sentences(_ text: String) -> [String] {
        var result = [String]()
        var current = ""
        var ended = false
        for i in text.indices {
            let c = text[i]
            if ended && !endings.contains(c) && !closers.contains(c) {
                result.append(current)
                current = ""
                ended = false
            }
            if current.isEmpty && c.isWhitespace { continue }
            current.append(c)
            guard endings.contains(c) else { continue }
            if c == "." {
                let next = text.index(after: i)
                if next != text.endIndex && text[next].isASCII && (text[next].isLetter || text[next].isNumber) {
                    continue  // Decimal number, hostname or initials.
                }
                let word = current.split(separator: " ").last?.lowercased() ?? ""
                if ["dr.", "mr.", "ms.", "mrs.", "e.g.", "i.e."].contains(word) { continue }
            }
            ended = true
        }
        if !current.isEmpty { result.append(current) }
        return result
    }
}
