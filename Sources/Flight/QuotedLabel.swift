import Foundation

extension Command {
    /// Keep the original caption, including interior spacing and punctuation.
    static func quotedTitle(_ source: String) -> String? {
        guard let first = source.first, first == "\"" || first == "“",
            source.last == (first == "\"" ? "\"" : "”"), source.count > 2
        else { return nil }
        let title = String(source.dropFirst().dropLast())
        guard title == title.trimmed, !title.contains(where: { "\"“”".contains($0) || $0.isNewline })
        else { return nil }
        return title
    }

    /// Match both sides of one explicitly delimited label. Nothing inside
    /// the quotes is an instruction. Keep the delimiters for exact lookup.
    static func quotedLocation(_ raw: String) -> Command? {
        guard let start = raw.firstIndex(where: { $0 == "\"" || $0 == "“" }),
            let end = raw.lastIndex(where: { $0 == "\"" || $0 == "”" }), start < end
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
        if head.isEmpty || head == "the" {
            guard roles.contains(tail) || (tail.isEmpty && verb != "show me ") else { return nil }
        } else {
            let cue = head.hasPrefix("the ") ? String(head.dropFirst(4)) : head
            guard tail.isEmpty,
                roles.contains(where: {
                    cue == $0 + " labeled" || cue == $0 + " labelled" || cue == $0 + " called"
                })
            else { return nil }
        }
        return .locate(quoted, verb == "click " ? nil : .pointer)
    }
}
