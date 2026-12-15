import Foundation

extension Command {
    /// Returns a draft for the user to edit. This path never grants permission,
    /// changes the meaning of Return, or processes observations or model output.
    public static func suggestion(for input: String) -> String? {
        guard input.utf8.count <= 160, !input.contains(where: { $0.isNewline }),
            case .model = parse(input)
        else { return nil }
        var request = instruction(input)
        if let prefix = ["could you ", "would you ", "can you "].first(where: {
            request.lowercased().hasPrefix($0)
        }) {
            request = instruction(String(request.dropFirst(prefix.count)))
        }
        if let last = request.last, ".!?".contains(last) { request.removeLast() }
        let words = request.lowercased().split(separator: " ")
        guard words.count >= 2, ["move", "go", "scroll"].contains(words[0]),
            ["up", "down"].contains(words[1]),
            [[], ["a", "bit"], ["a", "little"]].contains(Array(words.dropFirst(2)))
        else { return nil }
        return "Scroll " + words[1]
    }
}
