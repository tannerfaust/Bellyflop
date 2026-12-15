import Foundation

/// Follow-ups for the most recent drawing. Match whole requests to keep
/// ordinary prose, quoted text and desktop instructions out of this path.
public enum MarkEdit: Equatable, Sendable {
    case remove
    case size(larger: Bool)
    case style(color: String?, background: String?)

    static func parse(_ line: String) -> Self? {
        if [
            "remove last drawing", "remove the last drawing", "undo drawing", "remove that note",
            "clear the last note", "delete last mark", "erase that drawing",
        ].contains(line) {
            return .remove
        }
        let prefixes = ["make ", "change ", "set ", "turn "]
        guard let prefix = prefixes.first(where: line.hasPrefix) else { return nil }
        var body = String(line.dropFirst(prefix.count))
        if body.hasPrefix("the ") { body.removeFirst(4) }
        let subjects = [
            "background color", "background colour", "background", "text color", "text colour",
            "text", "label", "note", "line", "circle", "drawing", "it", "that",
        ]
        guard let key = subjects.first(where: { body.hasPrefix($0 + " ") }) else { return nil }
        var value = String(body.dropFirst(key.count + 1))
        if value.hasPrefix("to ") { value.removeFirst(3) }
        if ["bigger", "larger", "smaller"].contains(value), !key.hasPrefix("background") {
            return .size(larger: value != "smaller")
        }
        let named = [
            "black", "white", "yellow", "green", "blue", "orange", "red", "pink", "purple",
            "teal", "gray", "grey", "cyan", "indigo",
        ]
        guard
            named.contains(value)
                || (value.count == 7 && value.first == "#"
                    && value.dropFirst().allSatisfy({ $0.isASCII && $0.isHexDigit }))
        else { return nil }
        return key.hasPrefix("background")
            ? .style(color: nil, background: value) : .style(color: value, background: nil)
    }
}
