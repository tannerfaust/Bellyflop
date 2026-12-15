import Foundation

/// Small models sometimes declare victory after the first clause. Keep explicit
/// sequences in order and move on only when an action matches a named target.
/// This never issues an action. The planner still sees each new screen.
struct Instructions {
    private(set) var remaining: [String]
    private let original: String
    private var ordered = false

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
        ordered = true
        remaining = clauses
    }

    var current: String {
        guard let next = remaining.first else {
            return """
                All listed inputs have been performed. Check the result on the current screen.
                Only answer, ask or wait. Original request: \(original)
                """
        }
        if remaining.count == 1 { return next }
        return next + ". This is one step in a sequence. Perform only this step."
    }

    /// A clarification is valid at any stage. An annotation would end the
    /// turn without completing the requested inputs.
    func checkNext(_ action: Action) throws {
        guard ordered else { return }
        switch action {
        case .ask, .wait: return
        case .answer where remaining.isEmpty: return
        default:
            guard !remaining.isEmpty else {
                throw FlightError.message("All requested steps ran. Check the result before more input.")
            }
            guard action.controlsMac else {
                throw FlightError.message("The model stopped before completing the requested sequence.")
            }
        }
    }

    mutating func didPerform(_ action: Action, near label: String) {
        guard ordered, let clause = remaining.first else { return }
        // Keep a follow-up sentence for the planner, outside the control name.
        let step = clause.components(separatedBy: ". ")[0]
        let words = step.split(separator: " ", maxSplits: 1)
        guard words.count == 2 else { return }
        let subject = String(words[1]).folded
        let value: String
        switch (String(words[0]).folded, action) {
        case ("click", .click(_, 1, false)), ("choose", .click(_, 1, false)), ("select", .click(_, 1, false)):
            value = label.folded
        case ("open", .open(let name)), ("launch", .open(let name)): value = name.folded
        case ("press", .key):
            if Command.parse(step) == .act(action) { remaining.removeFirst() }
            return
        default: return
        }
        guard !value.isEmpty else { return }
        if [value, "the " + value, value + " button", "the " + value + " button"].contains(subject) {
            remaining.removeFirst()
        }
    }
}
