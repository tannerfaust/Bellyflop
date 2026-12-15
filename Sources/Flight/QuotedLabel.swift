import Foundation

extension Command {
    static let titleQuotes: [Character: Character] = [
        "\"": "\"", "“": "”", "‘": "’", "«": "»", "「": "」", "『": "』", "„": "“",
    ]

    /// Keep the original caption, including interior spacing and punctuation.
    static func quotedTitle(_ source: String) -> String? {
        guard let first = source.first, let closing = titleQuotes[first],
            source.last == closing, source.count > 2
        else { return nil }
        let title = String(source.dropFirst().dropLast())
        guard title == title.trimmed,
            !title.contains(where: { $0 == first || $0 == closing || $0.isNewline })
        else { return nil }
        return title
    }

    /// Match both sides of one explicitly delimited label. Nothing inside
    /// the quotes is an instruction. Keep the delimiters for exact lookup.
    static func quotedLocation(_ raw: String) -> Command? {
        guard let start = raw.firstIndex(where: { titleQuotes[$0] != nil }),
            let closing = titleQuotes[raw[start]], let end = raw.lastIndex(of: closing), start < end
        else { return nil }
        let quoted = String(raw[start...end])
        guard quotedTitle(quoted) != nil else { return nil }
        let prefix = String(raw[..<start]).lowercased()
        guard
            let verb = ["point to ", "point at ", "where is ", "show me where ", "show me ", "click "]
                .first(where: { prefix.hasPrefix($0) })
        else { return nil }
        let head = String(prefix.dropFirst(verb.count)).trimmed
        var tail = String(raw[raw.index(after: end)...]).lowercased().trimmed
        if let last = tail.last, ".?!".contains(last) { tail.removeLast() }
        if verb == "show me where " {
            if tail == "is" { tail = "" } else if tail.hasSuffix(" is") { tail.removeLast(3) }
        }
        let roles = ["button", "tab", "menu", "menu item", "field", "link", "control"]
        if head.isEmpty || head == "the" || head == "a" {
            guard roles.contains(tail) || (tail.isEmpty && verb != "show me ") else { return nil }
        } else {
            let article = head.hasPrefix("the ") ? 4 : (head.hasPrefix("a ") ? 2 : 0)
            let cue = head.dropFirst(article)
            let words = ["labeled", "labelled", "called", "named", "that says", "reading", "marked"]
            guard tail.isEmpty,
                roles.contains(where: { role in
                    words.contains { cue == role + " " + $0 }
                })
            else { return nil }
        }
        return .locate(quoted, verb == "click " ? nil : .pointer)
    }
}
