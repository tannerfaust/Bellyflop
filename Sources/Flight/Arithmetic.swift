import Foundation

/// Two-operand arithmetic stays on device and never opens an interpreter.
enum Arithmetic {
    static func answer(_ text: String) -> String? {
        guard text.utf8.count <= 128, text.utf8.contains(where: { (48...57).contains($0) }) else { return nil }
        let input = text.lowercased().trimmingCharacters(
            in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "?")))
        let pattern =
            /^(?:(?:what is|what's|what’s|calculate|compute)\s+)?([-+]?[0-9]{1,15}(?:\.[0-9]{1,4})?)\s*(\+|-|×|x|\*|\/|÷|plus|minus|times|multiplied by|divided by|% of|percent of)\s*([-+]?[0-9]{1,15}(?:\.[0-9]{1,4})?)$/
        guard let match = input.wholeMatch(of: pattern) else { return nil }
        let posix = Locale(identifier: "en_US_POSIX")
        guard let a = Decimal(string: String(match.1), locale: posix),
            let b = Decimal(string: String(match.3), locale: posix)
        else { return nil }
        let answer: Decimal
        switch match.2 {
        case "+", "plus": answer = a + b
        case "-", "minus": answer = a - b
        case "*", "x", "×", "times", "multiplied by": answer = a * b
        case "% of", "percent of": answer = (a * b) / 100
        default:
            guard b != 0 else { return "Division by zero is undefined." }
            answer = a / b
        }
        return NSDecimalNumber(decimal: answer).stringValue
    }
}
