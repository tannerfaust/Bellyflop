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
        // Keep conditionals and dictation intact.
        guard !["if ", "unless ", "until ", "type ", "note "].contains(where: { text.folded.hasPrefix($0) })
        else { return }
        let verbs = ["select", "click", "choose", "open", "launch", "press"]
        let steps = Command.instruction(text).replacingOccurrences(
            of: #"(?i),?\s+(?:and\s+)?then\s+"#,
            with: "\n", options: .regularExpression)
        guard steps.contains("\n") else { return }
        let clauses = steps.replacingOccurrences(
            of: #"(?i)\.\s+(?=(?:\#(verbs.joined(separator: "|"))) )"#,
            with: "\n", options: .regularExpression
        ).split(separator: "\n").map { Command.instruction(String($0)) }
        guard (2...6).contains(clauses.count),
            clauses.allSatisfy({ clause in
                verbs.contains(where: { clause.folded.hasPrefix($0 + " ") })
            })
        else { return }
        // A split inside a quoted title cannot yield complete launch commands.
        if text.contains(where: { Command.titleQuotes[$0] != nil }) {
            guard
                clauses.allSatisfy({ clause in
                    if case .act(.open) = Command.parse(clause) { return true }
                    return false
                })
            else { return }
        }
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

    /// A hidden later clause may qualify or retract the first step. Only
    /// skip launch review when the remaining inputs also parse exactly.
    func needsLaunchReview(_ action: Action) -> Bool {
        switch action {
        case .open: break
        default:
            // A shortcut or scroll isn't a substitute for opening the app.
            guard action.controlsMac, original.contains(/(?i)\b(?:open|launch)\b/) else { return false }
        }
        guard ordered, let next = remaining.first, targets(next, action, "") else { return true }
        return remaining.dropFirst().contains { clause in
            switch Command.parse(clause) {
            case .act(.open), .act(.key): false
            default: true
            }
        }
    }

    /// A clarification is valid at any stage. An annotation would end the
    /// turn without completing the requested inputs.
    func checkNext(_ action: Action, near label: String = "") throws {
        guard ordered else { return }
        switch action {
        case .ask, .wait: return
        case .answer where remaining.isEmpty: return
        default:
            guard let next = remaining.first else {
                throw FlightError.message("All requested steps ran. Check the result before more input.")
            }
            guard action.controlsMac else {
                throw FlightError.message("The model stopped before completing the requested sequence.")
            }
            if case .open = action, case .act(.open) = Command.parse(next),
                !targets(next, action, label)
            {
                throw FlightError.message("The model proposed a different app. Check the requested order.")
            }
            // Allow navigation to reveal a control, but reject an identified
            // later step before it can reach the classifier or a review card.
            if !targets(next, action, label),
                remaining.dropFirst().contains(where: { targets($0, action, label) })
            {
                throw FlightError.message("The model proposed a step out of order. Check the current screen.")
            }
        }
    }

    mutating func didPerform(_ action: Action, near label: String) {
        // Any click can hit a later target, but only a single left click completes a click step.
        if case .click(_, let count, let right) = action, count != 1 || right { return }
        if ordered, let clause = remaining.first, targets(clause, action, label) {
            remaining.removeFirst()
        }
    }

    private func targets(_ clause: String, _ action: Action, _ label: String) -> Bool {
        // A reporting condition such as Practice’s “Once …, answer Done”
        // stays in the prompt but is outside the name of the control.
        let step = clause.replacingOccurrences(
            of: #"(?i)\.\s+once\s+[^,]+,\s+(?:answer|report|confirm)\s+.*$"#,
            with: "", options: .regularExpression)
        let words = step.split(separator: " ", maxSplits: 1)
        guard words.count == 2 else { return false }
        let subject = String(words[1]).folded
        let verb = String(words[0]).folded
        switch action {
        case .click where ["click", "choose", "select"].contains(verb):
            let value = label.folded
            return !value.isEmpty
                && [value, "the " + value, value + " button", "the " + value + " button"].contains(subject)
        case .open(let name):
            guard case .act(.open(let requested)) = Command.parse(step) else { return false }
            return name.caseInsensitiveCompare(requested) == .orderedSame
        case .key(let chord):
            guard case .act(.key(let requested)) = Command.parse(step),
                let expected = KeyChord(requested)
            else { return false }
            return KeyChord(chord) == expected
        default: return false
        }
    }

    // Match Desktop.KeyPress aliases and modifier flags without changing the reviewed action.
    private struct KeyChord: Equatable {
        private static let aliases = [
            "enter": "return", "backspace": "delete", "control": "ctrl", "alt": "option",
        ]
        let key: String
        let modifiers: Set<String>

        init?(_ chord: String) {
            guard (try? Action.key(chord).validate()) != nil else { return nil }
            var parts = chord.lowercased().components(separatedBy: "+").map { Self.aliases[$0] ?? $0 }
            key = parts.removeLast()
            modifiers = Set(parts)
            guard modifiers.count == parts.count else { return nil }
        }
    }
}
