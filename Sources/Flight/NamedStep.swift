import Foundation

/// Only the original request can name a target or supply text. An app's
/// Accessibility tree is used to match those names, never as instructions.
public enum NamedStep: Equatable, Sendable {
    case enter(FormEntry)
    case press(String)
    case check(String, Bool)

    public var label: String {
        switch self {
        case .enter(let entry): entry.label
        case .press(let label), .check(let label, _): label
        }
    }

    var summary: String {
        switch self {
        case .enter(let entry): "Enter “\(entry.value)” in “\(entry.label)”"
        case .press(let label): "Click “\(label)”"
        case .check(let label, let checked): "\(checked ? "Check" : "Uncheck") “\(label)”"
        }
    }

    static func parse(_ input: String) -> [Self]? {
        guard input.utf8.prefix(2001).count <= 2000, !input.contains(where: \.isNewline) else { return nil }
        var text = input
        if let prefix = ["can you ", "could you ", "would you "].first(where: {
            text.lowercased().hasPrefix($0)
        }) {
            text = Command.instruction(String(text.dropFirst(prefix.count)))
            if text.last == "?" { text.removeLast() }
        }
        let formLead = text.prefix(while: { $0 != ":" }).lowercased()
        let form =
            [
                "fill in this form", "fill out this form", "fill this form", "fill out the form",
                "fill in the form", "fill the form",
            ].contains(formLead) && text.contains(":")
        if form { text = String(text.dropFirst(formLead.count + 1)).trimmed }
        guard
            form
                || text.range(
                    of: #"(?i)^(put|enter|use|set|fill|check|uncheck)\s"#,
                    options: .regularExpression) != nil,
            text.range(
                of:
                    #"(?i)\b(if|unless|maybe|either|or|except|instead|stop|cancel|don['’]t|not|without|before|after|until|once|twice|command|cmd|shortcut)\b"#,
                options: .regularExpression) == nil
        else { return nil }
        if text.last == "." { text.removeLast() }
        if text.lowercased().hasSuffix(" please") { text.removeLast(7) }
        let parts = text.replacingOccurrences(
            of: #"(?i),?\s+(?:and then|and|then)\s+|,\s+"#, with: "\n", options: .regularExpression
        ).components(separatedBy: "\n")
        guard (1...6).contains(parts.count) else { return nil }
        func clean(_ fragment: Substring) -> String? {
            let value = String(fragment).trimmed
            if let quoted = Command.quotedTitle(value) { return quoted }
            guard !value.isEmpty, value.allSatisfy({ $0.isLetter || $0.isNumber || " .-_'’+@&".contains($0) })
            else { return nil }
            return value
        }
        func name(_ fragment: Substring) -> String? {
            var text = String(fragment).trimmed
            if text.lowercased().hasPrefix("the ") { text.removeFirst(4) }
            for suffix in [" field", " button", " checkbox", " box"] where text.lowercased().hasSuffix(suffix) {
                text.removeLast(suffix.count)
                break
            }
            guard let label = clean(text[...]), label.count <= 80,
                ![
                    "front", "active", "next", "current", "this", "this text", "that", "here", "document",
                    "this window", "this page", "this app", "active window",
                ]
                .contains(label.lowercased())
            else { return nil }
            return label
        }
        var result: [Self] = []
        var labels = Set<String>()
        for (index, part) in parts.enumerated() {
            if let m = part.wholeMatch(of: #/(?i)(click|press|choose|check|uncheck) (?:on )?(.+)/#),
                let label = name(m.2)
            {
                let verb = m.1.lowercased()
                if verb == "check" || verb == "uncheck" {
                    guard
                        index > 0 || part.lowercased().hasSuffix("checkbox")
                            || part.lowercased().hasSuffix(" box")
                    else { return nil }
                    result.append(.check(label, verb == "check"))
                } else {
                    guard index == parts.count - 1, index > 0 else { return nil }
                    result.append(.press(label))
                }
                continue
            }
            let label: String?
            let value: String?
            if let m = part.wholeMatch(of: #/(?i)(?:set|fill(?: in| out)?) (.+?) (?:to|with) (.+)/#) {
                label = name(m.1)
                value = clean(m.2)
                if label?.lowercased() == "form" { return nil }
            } else if form, let m = part.wholeMatch(of: #/(?i)(?:my )?(.+?)(?: is |: )(.+)/#) {
                label = name(m.1)
                value = clean(m.2)
            } else if let m = part.wholeMatch(of: #/(?i)(?:put |enter |use )?(.+?) (?:into|in|for) (.+)/#),
                ["put ", "enter ", "use "].contains(where: { part.lowercased().hasPrefix($0) })
                    || (index > 0
                        && result.last.map {
                            if case .enter = $0 { return true }
                            return false
                        } == true)
            {
                label = name(m.2)
                value = clean(m.1)
            } else {
                return nil
            }
            guard let label, let value, !value.isEmpty, value.utf8.count <= 256,
                !["it", "that", "this", "the clipboard", "my password", "my email", "my name"].contains(
                    value.lowercased()),
                labels.insert(label.lowercased()).inserted
            else { return nil }
            result.append(.enter(FormEntry(label: label, value: value)))
        }
        return result
    }
}
