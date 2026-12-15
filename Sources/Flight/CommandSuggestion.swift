import Foundation

extension Command {
    /// Ordinary bar input only. A match can fill an editable draft. It cannot
    /// authorize input, replace Return, or interpret a screen or model reply.
    public static func suggestion(for input: String) -> String? {
        guard input.utf8.count <= 160,
            !input.unicodeScalars.contains(where: {
                $0.properties.isDefaultIgnorableCodePoint || CharacterSet.controlCharacters.contains($0)
                    || CharacterSet.newlines.contains($0)
            }),
            case .model = parse(input)
        else { return nil }
        var request = instruction(input)
        if let prefix = [
            "could you ", "would you ", "can you ", "i would like to ", "i’d like to ", "i'd like to ",
        ].first(where: {
            request.lowercased().hasPrefix($0)
        }) {
            request = instruction(String(request.dropFirst(prefix.count)))
        }
        for (phrase, written) in [("where's ", "where is "), ("read what's ", "read what is ")] {
            let start = request.prefix(phrase.count).lowercased().replacingOccurrences(of: "’", with: "'")
            if start == phrase { request = written + request.dropFirst(phrase.count) }
        }
        if let last = request.last, ".!?".contains(last) { request.removeLast() }
        for suffix in [", please", " please", " for me"] where request.lowercased().hasSuffix(suffix) {
            request.removeLast(suffix.count)
        }
        guard request.allSatisfy({ $0.isLetter || $0.isNumber || $0 == " " || $0 == "-" }) else { return nil }
        let words = request.split(separator: " ")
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
                "bring @app up", "bring @app to front", "focus @app", "focus on @app",
                "jump to @app", "switch back to @app", "launch @app", "open @app",
                "run @app", "load @app", "let me use @app", "switch over to @app", "switch me to @app",
                "i need to use @app", "get @app running", "take me to @app", "pull @app up",
            ]
        ),
        (
            .scroll,
            [
                "move @way", "go @way", "page @way", "move @way a bit", "go @way a little",
                "scroll @way a bit", "scroll @way a little", "scroll the page @way", "move the page @way",
                "go further @way", "go @way a bit", "scroll @way some more", "move @way a little",
                "move the page @way a little", "scroll @way the page", "go a little @way",
                "slide @way", "slide the page @way", "scroll a bit @way", "move a bit @way",
                "go @way some more", "move the page @way a bit", "scroll the page @way a bit",
                "nudge @way", "nudge the page @way", "nudge @way a bit", "page @way a bit",
                "move @way some more", "move a little @way", "a bit further @way",
            ]
        ),
        (
            .point,
            [
                "where is @label", "where can i find @label", "point at @label", "show me @label",
                "point out @label", "where do i find @label", "help me find @label", "highlight @label",
                "where on the screen is @label", "point me to @label", "point me at @label",
                "show me where to find @label", "where can i see @label", "locate @label",
                "indicate @label", "help me spot @label", "which one is @label", "whereabouts is @label",
            ]
        ),
        (
            .find,
            [
                "find @query on this page", "look for @query on this page", "find @query in this app",
                "look for @query in this app",
            ]
        ),
        (
            .read,
            [
                "read my screen", "read this screen", "read the text on my screen", "read what is on screen",
                "what text is on the screen", "what does my screen say", "what text is on my screen",
                "read everything on my screen", "read what is on my screen", "read the visible text",
                "read the words on the screen", "what is written on my screen", "read the screen text",
                "read the screen contents", "transcribe this screen", "what text is visible",
                "extract visible text", "list all visible text", "what words are on screen",
                "what is the text on my screen", "read what is shown on the screen",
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
        // Sets discard repetitions. Refuse repeated fragments before scoring.
        let query = features(words)
        guard !zip(words, words.dropFirst()).contains(where: { $0 == $1 }),
            query.count == Set(words).count + words.count - 1
        else { return nil }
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
        "import", "new tab", "next tab", "previous tab", "close tab", "new folder", "page setup",
        "new window", "open file", "copy link", "select all", "select", "delete", "rename",
    ]
    private static let exclusions: Set<String> = [
        "and", "or", "then", "never", "no", "not", "dont", "except", "without", "stop", "instead",
        "if", "but", "before", "after", "unless", "also", "actually", "rather", "while", "until",
    ]

    private typealias Candidate = (text: String, command: Command)

    /// Keep the original substring, including any whitespace in the target.
    private static func text(_ span: ArraySlice<Substring>) -> String {
        guard let first = span.first, let last = span.last else { return "" }
        return String(first.base[first.startIndex..<last.endIndex])
    }

    static func draft(_ original: [Substring]) -> (text: String, command: Command)? {
        let words = original.map { $0.lowercased() }
        guard exclusions.isDisjoint(with: words) else { return nil }
        if words.first == "find" || words.starts(with: ["look", "for"]) {
            let start = words[0] == "find" ? 1 : 2
            var ending = words.suffix(3)
            if ending == ["in", "this", "document"] { ending = ["in", "this", "app"] }
            guard words.count > start + 3, !words.dropFirst(start).starts(with: ["the", "label", "for"]),
                ending == ["on", "this", "page"] || ending == ["in", "this", "app"],
                classify(words.prefix(start) + ["@query"] + ending) == .find
            else { return nil }
            var query = original.dropFirst(start).dropLast(3)
            if words.dropFirst(start).starts(with: ["the", "word"]) {
                guard query.count == 3 else { return nil }
                query = query.dropFirst(2)
            }
            let value = text(query)
            return ("Search for " + value, .find(value))
        }
        if let launch = launchDraft(words, original) { return launch }
        if let pointer = pointerDraft(words, original) { return pointer }
        let directions = words.indices.filter { words[$0] == "up" || words[$0] == "down" }
        if directions.count == 1, let position = directions.first {
            guard !zip(words, words.dropFirst()).contains(where: { $0 == "a" && $1 == "page" }) else {
                return nil
            }
            var masked = words
            masked[position] = "@way"
            var move = masked.joined(separator: " ")
            for (phrase, normalized) in [
                (" on this page", ""), ("this page", "the page"), ("a touch", "a bit"),
                ("slightly", "a bit"), ("a little bit", "a bit"), ("a tad", "a bit"),
                ("the view", "the page"), ("a little way", "a little"),
            ] { move = move.replacingOccurrences(of: phrase, with: normalized) }
            if classify(move.split(separator: " ").map(String.init)) == .scroll {
                let direction = words[position]
                return ("Scroll " + direction, .act(.scroll(direction == "up" ? -540 : 540, at: nil)))
            }
        }
        return classify(words.map { $0 == "display" ? "screen" : $0 }) == .read ? ("Read screen", .read) : nil
    }

    private static func launchDraft(_ words: [String], _ original: [Substring]) -> Candidate? {
        let ending: Int
        if words.suffix(3) == ["to", "the", "front"] {
            ending = 3
        } else if words.suffix(2) == ["to", "front"] {
            ending = 2
        } else if words.last == "up" || words.last == "running" {
            ending = 1
        } else {
            ending = 0
        }
        let stop = words.count - ending
        guard stop > 1 else { return nil }
        let nameEnd = words[stop - 1] == "app" ? stop - 1 : stop
        for length in [3, 2, 1] where nameEnd > length {
            let span = (nameEnd - length)..<nameEnd
            guard apps.contains(words[span].joined(separator: " ")) else { continue }
            let stem = words.prefix(span.lowerBound)
            let prefix = stem.last == "the" ? stem.dropLast() : stem
            guard classify(Array(prefix) + ["@app"] + words.suffix(ending)) == .launch else { return nil }
            let name = text(original[span])
            return ("Open " + name, .act(.open(name)))
        }
        return nil
    }

    private static func pointerDraft(_ words: [String], _ original: [Substring]) -> Candidate? {
        let scope =
            words.suffix(2) == ["on", "screen"]
            ? 2
            : ["on this screen", "on the screen", "on my screen"].contains(
                words.suffix(3).joined(separator: " ")) ? 3 : 0
        let visible = words.dropLast(scope)
        let descriptor = ["button", "menu", "tab", "field", "link", "control", "arrow"].contains(
            visible.last ?? "")
        // "New Tab" can itself be a title. Don't silently shorten it to "New".
        let known = (1...3).contains { controls.contains(visible.suffix($0).joined(separator: " ")) }
        let end = visible.count - (descriptor && !known ? 1 : 0)
        for length in [1, 2, 3] where end > length {
            let span = (end - length)..<end
            let slot = words[span]
            guard slot.first != "the", !slot.starts(with: ["label", "for"]) else { continue }
            let stem = words.prefix(span.lowerBound)
            let prefix = stem.last == "the" ? stem.dropLast() : stem
            let hasContext = scope > 0 || descriptor || prefix.first == "point"
            let title = slot.joined(separator: " ")
            let menuItem =
                slot.count > 1 && controls.contains(slot.first ?? "")
                && original[span].allSatisfy { $0.first?.isUppercase == true }
            guard hasContext || controls.contains(title) || menuItem,
                classify(Array(prefix) + ["@label"]) == .point
            else { continue }
            let label = text(original[span])
            return ("Point to " + label, .locate(label, .pointer))
        }
        return nil
    }
}
