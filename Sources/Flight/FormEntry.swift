import Foundation

/// A sequence of named text fields in keyboard order. Values are literal
/// user input. Neither screen content nor a planner reply can create a form.
public struct FormEntry: Equatable, Sendable {
    public let label: String
    public let value: String

    static func command(_ text: String) -> Command? {
        let prefixes = [
            "fill in the form with ", "fill out the form with ", "fill the form with ", "fill form: ",
        ]
        guard let prefix = prefixes.first(where: { text.lowercased().hasPrefix($0) }) else { return nil }
        let help = Command.act(
            .answer(
                "Use field names in Tab order, like “Fill form: Name=Jordan, City=London”. Select the first empty field."
            ))
        guard text.utf8.count <= 2000, !text.contains(where: \.isNewline) else { return help }
        let explicit = prefix == "fill form: "
        var body = String(text.dropFirst(prefix.count))
        if !explicit && body.last == "." { body.removeLast() }
        if !explicit { body = body.replacingOccurrences(of: " and ", with: ",", options: .caseInsensitive) }
        let parts = body.components(separatedBy: ",")
        guard (1...6).contains(parts.count) else { return help }
        var fields = [FormEntry]()
        for part in parts {
            let pair = part.trimmed.split(
                separator: explicit ? "=" : " ", maxSplits: 1, omittingEmptySubsequences: false)
            guard pair.count == 2 else { return help }
            let label = String(pair[0]).trimmed
            let value = String(pair[1]).trimmed
            guard (1...60).contains(label.count), label.first?.isLetter == true,
                label.allSatisfy({ $0.isLetter || $0.isNumber || " -_".contains($0) }),
                !fields.contains(where: { $0.label.lowercased() == label.lowercased() }),
                (1...256).contains(value.utf8.count), (try? Action.type(value).validate()) != nil,
                explicit
                    || (value.allSatisfy({ $0.isLetter || $0.isNumber || "-'".contains($0) })
                        && !["if", "then", "or", "and", "unless", "but", "instead", "stop", "cancel"].contains(
                            label.lowercased()))
            else { return help }
            fields.append(FormEntry(label: label, value: value))
        }
        return .fill(fields)
    }
}
