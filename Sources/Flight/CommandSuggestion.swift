import Foundation

extension Command {
    /// Ordinary bar input only. A match can fill an editable draft. It cannot
    /// authorize input, replace Return, or interpret a screen or model reply.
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
        for suffix in [", please", " please", " for me"] where request.lowercased().hasSuffix(suffix) {
            request.removeLast(suffix.count)
        }
        guard request.allSatisfy({ $0.isLetter || $0.isNumber || $0 == " " || $0 == "-" }) else { return nil }
        let words = request.split(separator: " ").map(String.init)
        guard (2...14).contains(words.count), let candidate = Intent.draft(words),
            parse(candidate.text) == candidate.command
        else { return nil }
        return candidate.text
    }
}

/// A small nearest-neighbor classifier over labeled requests. Replace a
/// verified slot with a token before scoring, never guess or autocorrect it.
private enum Intent: Sendable {
    case launch, scroll, point, find, read, other

    private static let samples: [(Intent, [String])] = [
        (
            .launch,
            [
                "bring up @app", "switch to @app", "pull up @app", "start @app", "fire up @app",
                "go to @app", "show me @app", "start up @app", "bring @app to the front",
            ]
        ),
        (
            .scroll,
            [
                "move @way", "go @way", "page @way", "move @way a bit", "go @way a little",
                "scroll @way a bit", "scroll @way a little", "scroll the page @way", "move the page @way",
                "go further @way", "go @way a bit", "scroll @way some more", "move @way a little",
                "move the page @way a little", "scroll @way the page", "go a little @way",
            ]
        ),
        (
            .point,
            [
                "where is @label", "where can i find @label", "point at @label", "show me @label",
                "point out @label", "where do i find @label", "help me find @label", "highlight @label",
            ]
        ),
        (.find, ["find @query on this page", "look for @query on this page", "find @query in this app"]),
        (
            .read,
            [
                "read my screen", "read this screen", "read the text on my screen", "read what is on screen",
                "what text is on the screen", "what does my screen say", "what text is on my screen",
            ]
        ),
        (
            .other,
            [
                "move the image @way", "go @way a folder", "move @way a line", "read my screen aloud",
                "what is @label", "what is @app", "where is @app", "show me how to start @app",
                "set up @app", "scroll @way to @label", "look for @query online", "switch from @app",
            ]
        ),
    ]

    private static func features(_ words: [String]) -> Set<String> {
        var result = Set(words)
        for (a, b) in zip(words, words.dropFirst()) { result.insert(a + " " + b) }
        return result
    }

    private static let index = samples.map { kind, phrases in
        let tokens = phrases.map { $0.split(separator: " ").map(String.init) }
        return (kind, Set(tokens.joined()), tokens.map(features))
    }

    private static func classify(_ words: [String]) -> Self? {
        let query = features(words)
        var best = 0.0
        var runnerUp = 0.0
        var label = Self.other
        for (kind, vocabulary, examples) in index {
            if kind != .other && !words.allSatisfy(vocabulary.contains) { continue }
            var score = 0.0
            for example in examples {
                let common = query.count(where: example.contains)
                score = max(score, 2 * Double(common) / Double(example.count + query.count))
            }
            if score > best {
                runnerUp = best
                best = score
                label = kind
            } else {
                runnerUp = max(runnerUp, score)
            }
        }
        // Similarity and separation are independent rejection criteria.
        guard best >= 0.78, best - runnerUp >= 0.12, label != .other else { return nil }
        return label
    }

    // A partial app name must not turn into a different launch while typing.
    // Other installed apps remain accessible via the explicit Open command.
    private static let apps: Set<String> = [
        "safari", "calculator", "notes", "textedit", "finder", "calendar", "preview", "maps", "mail",
        "reminders", "messages", "music", "photos", "pages", "numbers", "keynote", "xcode", "slack",
        "firefox", "google chrome", "visual studio code", "system settings", "quicktime player",
    ]
    private static let controls: Set<String> = [
        "save", "save as", "cancel", "done", "apply", "edit", "file", "view", "help", "search",
        "open", "settings", "preferences", "share", "send", "export", "print", "continue", "ok",
        "next", "back", "close", "add", "sign in", "download", "undo", "redo", "copy", "paste",
    ]
    private static let exclusions: Set<String> = [
        "and", "or", "then", "never", "no", "not", "dont", "except", "without", "stop", "instead",
        "if", "but", "before", "after", "unless", "also", "actually", "rather", "while", "until",
    ]

    static func draft(_ original: [String]) -> (text: String, command: Command)? {
        let words = original.map { $0.lowercased() }
        guard exclusions.isDisjoint(with: words) else { return nil }

        for ending in [["on", "this", "page"], ["in", "this", "app"]]
        where words.suffix(ending.count).elementsEqual(ending) {
            let start = words.starts(with: ["look", "for"]) ? 2 : 1
            guard start == 2 || words.first == "find" else { return nil }
            let body = original.dropFirst(start).dropLast(ending.count)
            guard !body.isEmpty, classify(words.prefix(start) + ["@query"] + ending) == .find else {
                return nil
            }
            let value = body.joined(separator: " ")
            return ("Search for " + value, .find(value))
        }
        let end = words.suffix(3) == ["to", "the", "front"] ? 3 : 0
        for length in [3, 2, 1] where words.count > length + end {
            let name = original.dropLast(end).suffix(length).joined(separator: " ")
            if apps.contains(name.lowercased()) {
                let masked = words.dropLast(length + end) + ["@app"] + words.suffix(end)
                if classify(Array(masked)) == .launch { return ("Open " + name, .act(.open(name))) }
            }
        }

        let described = ["button", "menu", "tab", "field", "link"].contains(words.last ?? "")
        let labels = original.dropLast(described ? 1 : 0)
        for length in [3, 2, 1] where labels.count > length {
            let slot = labels.suffix(length)
            guard slot.first?.lowercased() != "the" else { continue }
            let title = slot.joined(separator: " ")
            let stem = words.prefix(labels.count - length)
            let prefix = stem.last == "the" ? stem.dropLast() : stem
            if described || controls.contains(title.lowercased()),
                classify(Array(prefix) + ["@label"]) == .point
            {
                return ("Point to " + title, .locate(title, .pointer))
            }
        }
        let directions = words.indices.filter { words[$0] == "up" || words[$0] == "down" }
        if directions.count == 1, let position = directions.first {
            var masked = words
            masked[position] = "@way"
            if classify(masked) == .scroll {
                let direction = words[position]
                return ("Scroll " + direction, .act(.scroll(direction == "up" ? -540 : 540, at: nil)))
            }
        }
        return classify(words) == .read ? ("Read screen", .read) : nil
    }
}
