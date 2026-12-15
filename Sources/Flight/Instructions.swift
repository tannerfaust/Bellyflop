import Foundation

/// Small models sometimes declare victory after the first clause. Keep explicit
/// sequences in order and move on only when an action matches a named target.
/// This never issues an action. The planner still sees each new screen.
struct Instructions {
    private(set) var remaining: [String]
    private let original: String
    init(_ text: String) {
        original = text
        remaining = [text]
        // Keep quoted text, conditionals and dictation intact.
        guard !text.contains("\""), !text.contains("“"),
            !["if ", "unless ", "until ", "type ", "note "].contains(where: { text.folded.hasPrefix($0) })
        else { return }
        let clauses = text.replacingOccurrences(
            of: #"(?i),?\s+(?:and\s+)?then\s+"#,
            with: "\n", options: .regularExpression
        ).split(separator: "\n").map { String($0).trimmed }
        let verbs = ["select ", "click ", "choose ", "open ", "launch ", "press "]
        guard (2...6).contains(clauses.count),
            clauses.allSatisfy({ clause in
                verbs.contains(where: { clause.folded.hasPrefix($0) })
            })
        else { return }
        remaining = clauses
    }

    var current: String {
        guard let next = remaining.first else { return original }
        if remaining.count == 1 { return next }
        return next + ". This is one step in a sequence. Perform only this step."
    }

    mutating func didPerform(_ action: Action, near label: String) {
        guard let clause = remaining.first, remaining.count > 1 else { return }
        let value: String
        switch action {
        case .click: value = label
        case .open(let name): value = name
        case .key(let key): value = key
        default: return
        }
        let subject = clause.split(separator: " ", maxSplits: 1).dropFirst().joined().folded
        if !value.folded.isEmpty
            && [
                value.folded, "the " + value.folded, value.folded + " button",
                "the " + value.folded + " button",
            ].contains(subject)
        {
            remaining.removeFirst()
        }
    }
}
