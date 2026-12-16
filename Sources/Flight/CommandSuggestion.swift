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
            "could you ", "would you ", "can you ", "could we ", "can we ", "let's ", "let’s ",
            "i would like to ", "i’d like to ", "i'd like to ", "i want to ", "i need you to ",
            "i'd like you to ", "i’d like you to ",
        ].first(where: {
            request.lowercased().hasPrefix($0)
        }) {
            request = instruction(String(request.dropFirst(prefix.count)))
        }
        if let quoted = Intent.namedApp(request) {
            let draft = "Launch " + quoted
            guard let title = Command.literalLaunchTitle(in: draft),
                case .act(.open(let parsed)) = parse(draft), title.utf8.elementsEqual(parsed.utf8)
            else { return nil }
            return draft
        }
        if let value = Intent.insertion(request) {
            let draft = "Type: " + value
            guard case .act(.type(let parsed)) = parse(draft), parsed.utf8.elementsEqual(value.utf8),
                (try? Action.type(parsed).validate()) != nil
            else { return nil }
            return draft
        }
        if let caption = Intent.quotedPointer(request) {
            let draft = "Point to " + caption
            guard case .locate(let parsed, .pointer) = parse(draft), parsed.utf8.elementsEqual(caption.utf8)
            else { return nil }
            return draft
        }
        if let value = Intent.scopedFind(request) {
            let draft = "Find: " + value
            guard case .find(let parsed) = parse(draft), parsed.utf8.elementsEqual(value.utf8) else {
                return nil
            }
            return draft
        }
        for (phrase, written) in [("where's ", "where is "), ("read what's ", "read what is ")] {
            let start = request.prefix(phrase.count).lowercased().replacingOccurrences(of: "’", with: "'")
            if start == phrase { request = written + request.dropFirst(phrase.count) }
        }
        // Trailing courtesy words or punctuation may belong to a terminal search term or title.
        let lower = request.lowercased()
        let terminalSlot =
            lower.hasPrefix("search ")
            || Intent.captionCue(lower.split(separator: " ").map(String.init)) != nil
        if let last = request.last, ".!?".contains(last) {
            guard !terminalSlot || last == "?" else { return nil }
            request.removeLast()
        }
        for suffix in [", please", " please", " for me"] where request.lowercased().hasSuffix(suffix) {
            guard !terminalSlot else { return nil }
            request.removeLast(suffix.count)
        }
        guard request.allSatisfy({ $0.isLetter || $0.isNumber || $0 == " " || $0 == "-" }) else {
            return nil
        }
        if request.lowercased().hasPrefix("tell me where "), request.lowercased().hasSuffix(" is") {
            request = "where is " + request.dropFirst("tell me where ".count).dropLast(3)
        }
        let words = request.split(separator: " ")
        guard (2...14).contains(words.count), let candidate = Intent.draft(words),
            parse(candidate.text) == candidate.command
        else { return nil }
        return candidate.text
    }
}

extension LabelMap {
    /// After a full lookup misses, “show me where the Cedar mode tab is”
    /// can refer to Cedar mode, The Cedar mode, or Cedar mode tab. Require
    /// one complete visible caption, without a second capture or a model.
    func guideCaptions(for query: String, in goal: String) -> [Entry] {
        guard Command.instruction(goal).lowercased().hasPrefix("show me where "),
            query.lowercased().hasPrefix("the "),
            // In this synthetic question the leading article is grammar.
            // Keep the user's casing in the caption candidates below.
            let draft = Command.suggestion(for: "Where is the " + query.dropFirst(4) + "?"),
            case .locate(let title, .pointer) = Command.parse(draft)
        else { return [] }
        let subject = String(query.dropFirst(4)).trimmed
        // Never remove a qualifier or a second task. Only a single
        // recognized role may follow the exact title in the user's words.
        guard subject == title || Intent.descriptors.contains(where: { subject == title + " " + $0 })
        else { return [] }
        let captions = [title, subject, "the " + title]
        return entries.filter { row in
            captions.contains { $0.caseInsensitiveCompare(row.text) == .orderedSame }
        }
    }
}

/// Match the entire request after replacing a verified span with a typed slot.
/// A known app or a direction by itself is never enough to suggest an action.
private enum Intent: Sendable {
    case launch, scroll, point, read, ambiguous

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
                "get @app open", "bring @app forward", "put @app in front", "make @app active",
                "go back to @app", "jump over to @app", "take me over to @app", "take me into @app",
                "let me see @app", "switch me over to @app", "jump into @app",
                "bring @app to the foreground", "take me back to @app",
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
                "slide @way a bit", "slide @way a little", "slide the page @way a little",
                "slide the page @way a bit", "scroll a little @way", "scroll the page @way a little",
                "nudge @way a little", "nudge the page @way a little", "nudge the page @way a bit",
                "a little further @way", "go a bit @way", "go @way the page", "go @way a bit more",
                "scroll further @way", "scroll @way further", "scroll @way a bit more",
                "take me further @way the page", "go further @way the page", "go @way a little more",
                "show me a bit @way the page", "let me see a bit @way the page",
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
                "point me towards @label", "where would i find @label", "guide me to @label",
                "where on this screen is @label", "where on my screen is @label", "where exactly is @label",
                "show the location of @label", "which button says @label",
                "show me which button says @label",
                "which part of this screen says @label", "which part of my screen says @label",
                "flag @label",
            ]
        ),
        (
            .read,
            [
                "read my screen", "read this screen", "read the text on my screen",
                "read what is on screen",
                "what text is on the screen", "what does my screen say", "what text is on my screen",
                "read everything on my screen", "read what is on my screen", "read the visible text",
                "read the words on the screen", "what is written on my screen", "read the screen text",
                "read the screen contents", "transcribe this screen", "what text is visible",
                "extract visible text", "list all visible text", "what words are on screen",
                "what is the text on my screen", "read what is shown on the screen",
                "read the text on screen", "read the words on screen", "what does this screen say",
                "what does the screen say", "what text can you see", "what is written on the screen",
                "what is written on this screen", "what are the words i can see",
                "read the contents of the screen",
                "tell me what is written here", "tell me what my screen says",
                "show me the text you can see",
                "transcribe the visible text", "extract the visible text", "give me all visible text",
                "read the contents of this screen", "read the current screen",
                "extract the text from my screen",
            ]
        ),
    ]

    private static let patterns = Dictionary(
        samples.flatMap { kind, phrases in phrases.map { ($0, kind) } },
        uniquingKeysWith: { a, b in a == b ? a : .ambiguous })

    private static func classify(_ words: [String]) -> Self? {
        patterns[words.joined(separator: " ")]
    }

    private static let exclusions: Set<String> = [
        "and", "or", "then", "never", "no", "not", "dont", "except", "without", "stop", "instead",
        "if", "but", "before", "after", "unless", "also", "actually", "rather", "while", "until",
        "when", "whenever", "once", "provided", "assuming", "plus", "followed", "otherwise",
        "avoid", "skip", "refrain", "neither", "nor", "cannot", "cant", "nevermind",
        "twice", "thrice", "during", "pending", "tomorrow", "later", "afterwards",
    ]

    private static func allowed(_ words: [String]) -> Bool {
        exclusions.isDisjoint(with: words)
            && !words.contains(where: { word in
                word.contains("-") && word.split(separator: "-").contains { exclusions.contains(String($0)) }
            })
    }

    private typealias Candidate = (text: String, command: Command)

    /// Keep the original substring, including any whitespace in the target.
    private static func text(_ span: ArraySlice<Substring>) -> String {
        guard let first = span.first, let last = span.last else { return "" }
        return String(first.base[first.startIndex..<last.endIndex])
    }

    static func draft(_ original: [Substring]) -> (text: String, command: Command)? {
        let words = original.map { $0.lowercased() }
        if let range = queryRange(words) {
            let marked = ["word", "term", "phrase"].contains(words[range.lowerBound - 1])
            guard validQuery(original[range], marked: marked) else { return nil }
            let value = text(original[range])
            return ("Search for " + value, .find(value))
        }
        guard allowed(words) else { return nil }
        if let launch = launchDraft(words, original) { return launch }
        if readsScreen(words) { return ("Read screen", .read) }
        if let pointer = pointerDraft(words, original) { return pointer }
        if let direction = scrollDirection(words) {
            return ("Scroll " + direction, .act(.scroll(direction == "up" ? -540 : 540, at: nil)))
        }
        return nil
    }

    // Require an explicit local scope. Match the wrapper before slicing the original string.
    private static let scopes = [
        "this page", "the page", "the current page", "the active page",
        "this document", "the document", "the current document", "the active document",
        "this app", "the current app", "the active app", "this window",
    ]

    private static let findFrames = scopes.filter { $0 != "the page" && $0 != "the document" }
        .flatMap { noun -> [(String, String)] in
            let scope = (noun.hasSuffix("page") ? "on " : "in ") + noun
            return [
                ("find \(scope) ", ""), ("\(scope) find ", ""), ("\(scope), find ", ""),
                ("find ", " \(scope)"),
            ]
        }

    // Require a complete local frame outside a single literal. Only the
    // wrapper may lose punctuation. A trailing unquoted token cannot.
    static func scopedFind(_ request: String) -> String? {
        let punctuated = request.last.map { ".!?".contains($0) } == true
        let body = request.dropLast(punctuated ? 1 : 0)
        let lower = body.lowercased()
        guard lower.hasPrefix("find ") || lower.hasPrefix("in ") || lower.hasPrefix("on "),
            let (prefix, suffix) = findFrames.first(where: {
                lower.hasPrefix($0.0) && ($0.1.isEmpty || lower.hasSuffix($0.1))
            })
        else { return nil }
        let raw = String(body.dropFirst(prefix.count).dropLast(suffix.count)).trimmed
        let marked = raw.lowercased().hasPrefix("the words ")
        let value = marked ? String(raw.dropFirst("the words ".count)).trimmed : raw
        if let literal = Command.quotedTitle(value) {
            guard
                !literal.contains(where: {
                    $0 != "’" && (Command.titleQuotes[$0] != nil || Command.titleQuotes.values.contains($0))
                })
            else { return nil }
            return literal
        }
        // Other trailing-scope forms keep their existing Search for draft.
        // For two unquoted terms require a marker or a numbered identifier.
        // Longer spans and descriptions need explicit quotes.
        let words = value.split(separator: " ")
        guard words.count <= 2, suffix.isEmpty ? !punctuated : marked,
            marked || words.count == 1 || value.contains(where: { $0.isNumber }),
            value.allSatisfy({ $0.isLetter || $0.isNumber || $0 == " " || $0 == "-" }),
            validQuery(words[...], marked: marked)
        else { return nil }
        return value
    }

    private static func queryRange(_ words: [String]) -> Range<Int>? {
        if words.first == "search", let end = words.firstIndex(of: "for"), end + 1 < words.count {
            let start = ["within", "inside", "in"].contains(words[1]) ? 2 : 1
            guard end > start, scopes.contains(words[start..<end].joined(separator: " ")) else {
                return nil
            }
            return (end + 1)..<words.count
        }
        let start: Int
        if words.starts(with: ["look", "for"]) {
            start = 2
        } else if words.starts(with: ["use", "find", "to", "locate"]) {
            start = 4
        } else if words.first == "find" || words.first == "locate" {
            start = 1
        } else {
            return nil
        }
        guard let boundary = words.lastIndex(where: { ["on", "in", "within"].contains($0) }),
            boundary > start, scopes.contains(words.suffix(from: boundary + 1).joined(separator: " "))
        else { return nil }
        let query = words[start..<boundary]
        if query.starts(with: ["the", "word"]) || query.starts(with: ["the", "term"]) {
            return query.count == 3 ? (start + 2)..<boundary : nil
        }
        if query.starts(with: ["the", "phrase"]) && query.count > 2 { return (start + 2)..<boundary }
        if query.count > 2, query.suffix(2) == ["using", "find"] {
            return start..<(boundary - 2)
        }
        return start..<boundary
    }

    // A span is never a general instruction, an ordinal reference or a description of a search.
    private static let indirect: Set<String> = [
        "a", "an", "the", "my", "your", "his", "her", "our", "their", "it", "that", "this", "those",
        "some", "any", "another", "every", "all", "anything", "something", "everything",
        "first", "second", "third", "fourth", "fifth", "last", "closest", "nearest", "previous",
        "who", "where", "whether", "why", "what", "how", "which",
    ]

    private static func validQuery(_ original: ArraySlice<Substring>, marked: Bool) -> Bool {
        let query = original.map { $0.lowercased() }
        // Unmarked descriptions and quantities don't name a literal.
        // Require a title or an identifier and decline common categories.
        if !marked {
            guard original.allSatisfy({ $0.first?.isUppercase == true || $0.first?.isNumber == true }),
                original.count == 1 || original.first?.first?.isNumber != true,
                ![
                    "errors", "mistakes", "issues", "typos", "links", "details", "numbers", "addresses",
                    "prices", "tasks", "duplicates", "problems",
                ].contains(query.last ?? "")
            else { return false }
        }
        // A participle after “the words” may introduce a condition, e.g.
        // “sorted alphabetically”. These phrases need explicit quotes.
        guard let first = query.first, query.count <= 6, allowed(query), !indirect.contains(first),
            !marked || query.count == 1 || (first != "written" && !(first.count > 3 && first.hasSuffix("ed"))),
            !["out", "similar", "next", "newest", "i", "we", "you", "they", "he", "she"].contains(first),
            !descriptors.contains(query.last ?? ""), captionWords.isDisjoint(with: query),
            !query.contains(where: {
                [
                    "press", "click", "type", "copy", "send", "delete", "translate", "in", "on", "within",
                    "using", "from", "to", "by", "for", "similar", "under", "marked", "containing",
                    "online", "next", "only", "as", "instead", "except", "that", "which", "with",
                    "starting", "ending", "beginning", "like", "near", "above", "below", "around", "between",
                    "highlighted", "matching", "please", "now", "scroll", "open", "select", "launch",
                    "search", "find", "replace", "paste", "tap",
                ].contains($0)
            })
        else { return false }
        return query.allSatisfy { $0.contains(where: { $0.isLetter || $0.isNumber }) }
    }

    private static let directions = [
        "up": "up", "upward": "up", "upwards": "up",
        "down": "down", "downward": "down", "downwards": "down",
    ]

    private static func scrollDirection(_ words: [String]) -> String? {
        var parts = words
        // “Higher” and “lower” can refer to unrelated adjustments without a page reference.
        let onPage = parts.suffix(3) == ["on", "this", "page"] || parts.suffix(3) == ["on", "the", "page"]
        if onPage {
            parts.removeLast(3)
            if let word = parts.last, word == "higher" || word == "lower" {
                parts.removeLast()
                parts += [word == "higher" ? "up" : "down", "the", "page"]
            }
        }
        guard let position = parts.firstIndex(where: { directions[$0] != nil }),
            let direction = directions[parts[position]]
        else { return nil }
        parts[position] = "@way"
        if ["shift", "push", "ease", "roll"].contains(parts.first ?? ""),
            !Set(parts).isDisjoint(with: ["view", "page"])
        {
            parts[0] = "move"
        }
        for (phrase, replacement) in scrollPhrases {
            if let span = parts.firstRange(of: phrase) { parts.replaceSubrange(span, with: replacement) }
        }
        return classify(parts) == .scroll ? direction : nil
    }

    // Whole tokens only. In particular, “a bit” must not consume the start of “a bitmap”.
    private static let scrollPhrases: [([String], [String])] = [
        (["this", "page"], ["the", "page"]), (["the", "current", "page"], ["the", "page"]),
        (["this", "view"], ["the", "page"]), (["the", "view"], ["the", "page"]),
        (["scroll", "this", "document"], ["scroll", "the", "page"]),
        (["scroll", "the", "document"], ["scroll", "the", "page"]),
        (["just", "a"], ["a"]), (["a", "little", "bit"], ["a", "bit"]),
        (["a", "little", "way"], ["a", "little"]), (["a", "notch"], ["a", "bit"]),
        (["a", "touch"], ["a", "bit"]), (["slightly"], ["a", "bit"]),
        (["a", "tad"], ["a", "bit"]), (["farther"], ["further"]),
    ]

    private static func readsScreen(_ words: [String]) -> Bool {
        let tokens = words.map { ["display", "monitor"].contains($0) ? "screen" : $0 }
        if classify(tokens) == .read { return true }
        guard tokens.last == "screen", let on = tokens.lastIndex(of: "on"),
            ["screen", "my screen", "the screen", "this screen", "the current screen"]
                .contains(tokens.suffix(from: on + 1).joined(separator: " "))
        else { return false }
        let prefix = tokens.prefix(on).joined(separator: " ")
        return [
            "read the text", "read all text", "read the words", "read all the words",
            "read the visible text", "read the visible words", "read everything", "read what is",
            "read what is shown", "what text is", "what words are", "what words are visible",
            "show all words", "show all text", "show me all text", "tell me the text",
            "list the words", "list all the text", "grab the writing",
        ].contains(prefix)
    }

    // A quoted document or window can also follow “bring up”. Require
    // an explicit application role and a complete launch request.
    static func namedApp(_ request: String) -> String? {
        guard let start = request.firstIndex(where: { Command.titleQuotes[$0] != nil }),
            let close = Command.titleQuotes[request[start]], let end = request.lastIndex(of: close),
            start < end, request[..<start].last == " "
        else { return nil }
        let quoted = String(request[start...end])
        guard let title = Command.quotedTitle(quoted), eligibleApp(title) else { return nil }
        var head = request[..<start].lowercased().split(separator: " ").map(String.init)
        var tail = request[request.index(after: end)...].lowercased()
        if let last = tail.last, ".?!".contains(last) { tail.removeLast() }
        guard tail.isEmpty || tail.first == " " else { return nil }
        var ending = tail.split(separator: " ").map(String.init)
        let roles = ["app", "application"]
        if roles.contains(ending.first ?? "") {
            ending.removeFirst()
        } else {
            if head.last == "called" || head.last == "named" { head.removeLast() }
            guard roles.contains(head.last ?? "") else { return nil }
            head.removeLast()
        }
        if head.last == "the" { head.removeLast() }
        guard head != ["show", "me"], head != ["let", "me", "see"],
            classify(head + ["@app"] + ending) == .launch
        else { return nil }
        return quoted
    }

    private static func eligibleApp(_ title: String) -> Bool {
        guard !title.contains("."), singleLiteral(title) else { return false }
        // Be conservative with file and relative references, even in quotes.
        var words = title.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        if words.first == "the" { words.removeFirst() }
        guard let first = words.first, let last = words.last, !first.allSatisfy(\.isNumber),
            ![
                "this", "that", "these", "those", "my", "your", "it", "them", "one", "another",
                "current", "other", "selected", "highlighted", "active", "last", "next", "recent",
                "previous", "latest", "newest", "first", "second", "third",
            ].contains(first)
        else { return false }
        let object = last.hasSuffix("s") ? last.dropLast() : last
        return ![
            "app", "application", "one", "file", "folder", "document", "window", "tab", "website", "link",
            "page", "item", "selection", "attachment", "bookmark", "browser",
        ].contains(object)
    }

    private static func singleLiteral(_ value: String) -> Bool {
        // Reject a second quoted span, including mismatched delimiters.
        // Apostrophes within words are literal characters.
        for index in value.indices {
            let c = value[index]
            if c == "'" || c == "’" {
                guard value[..<index].last?.isLetter == true,
                    value[value.index(after: index)...].first?.isLetter == true
                else { return false }
            } else if Command.titleQuotes[c] != nil || Command.titleQuotes.values.contains(c) {
                return false
            }
        }
        return true
    }

    private static func launchDraft(_ words: [String], _ original: [Substring]) -> Candidate? {
        let ending: Int
        if words.suffix(3) == ["to", "the", "front"] || words.suffix(3) == ["to", "the", "foreground"] {
            ending = 3
        } else if words.suffix(2) == ["to", "front"] || words.suffix(2) == ["in", "front"] {
            ending = 2
        } else if ["up", "running", "open", "active", "forward"].contains(words.last ?? "") {
            ending = 1
        } else {
            ending = 0
        }
        let stop = words.count - ending
        guard stop > 1 else { return nil }
        let nameEnd = ["app", "application"].contains(words[stop - 1]) ? stop - 1 : stop
        for length in [3, 2, 1] where nameEnd > length {
            let span = (nameEnd - length)..<nameEnd
            guard Command.knownAppNames.contains(words[span].joined(separator: " ")) else { continue }
            let stem = words.prefix(span.lowerBound)
            let prefix = stem.last == "the" ? stem.dropLast() : stem
            guard classify(Array(prefix) + ["@app"] + words.suffix(ending)) == .launch else { return nil }
            // “The Notes” may be a different app from “Notes”.
            let article = span.lowerBound - 1
            if stem.last == "the", original[article].first?.isUppercase == true {
                let title = text(original[article..<nameEnd])
                return ("Launch “" + title + "”", .act(.open(title)))
            }
            let name = text(original[span])
            return ("Open " + name, .act(.open(name)))
        }
        return nil
    }

    private static let captionWords: Set<String> = [
        "says", "labeled", "labelled", "named", "called", "reading",
    ]
    static let descriptors: Set<String> = [
        "button", "menu", "tab", "field", "link", "control", "arrow",
    ]

    // A word such as “reading” can be part of “Reading mode”. Treat it as
    // a cue only after a question or a control that introduces a caption.
    static func captionCue(_ words: [String]) -> Int? {
        guard let cue = words.firstIndex(where: captionWords.contains) else { return nil }
        if classify(Array(words[...cue]) + ["@label"]) == .point { return cue }
        var head = words[..<cue]
        if words[cue] == "says", head.last == "that" { head = head.dropLast() }
        guard let kind = head.last, descriptors.contains(kind) else { return nil }
        head = head.dropLast()
        if head.last == "the" { head = head.dropLast() }
        return classify(Array(head) + ["@label"]) == .point ? cue : nil
    }

    // Only the user's current insertion point. Choosing another field,
    // replacing its contents or submitting text would require more steps.
    private static let fields = Set(
        ["in", "into"].flatMap { preposition in
            ["this", "the current", "the active", "the focused"].flatMap { location in
                ["field", "text field", "text box", "input field", "input"].map {
                    [preposition, location, $0].joined(separator: " ")
                }
            }
        })

    // A first-pass refusal for credential labels, code-like values and
    // spreadsheet formulas. Compare a normalized copy, never rewrite the slot.
    private static let sensitive: Set<Substring> = [
        "password", "passcode", "passphrase", "pwd", "pin", "token", "otp", "secret", "key", "apikey",
        "bearer", "authorization", "cvv", "code", "seed", "credential", "credentials",
    ]

    private static func eligibleEntry(_ value: String) -> Bool {
        guard !value.isEmpty, value == value.trimmed, singleLiteral(value) else { return false }
        let check = value.precomposedStringWithCompatibilityMapping.lowercased()
        guard let first = check.unicodeScalars.first, !"=+-@−".unicodeScalars.contains(first) else {
            return false
        }
        let words = check.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        guard sensitive.isDisjoint(with: words), !words.joined(separator: " ").contains("pass phrase")
        else { return false }
        let digits = check.filter(\.isNumber).count
        if digits >= 4 && !check.contains(where: \.isLetter) { return false }
        if digits > 0 && check.count >= 16 && !check.contains(where: \.isWhitespace) { return false }
        return true
    }

    static func insertion(_ request: String) -> String? {
        guard
            let start = request.indices.first(where: {
                Command.titleQuotes[request[$0]] != nil || (request[$0] == "'" && request[..<$0].last == " ")
            }), request[..<start].last == " "
        else { return nil }
        // A contraction in “where I'm typing” is outside the literal.
        let close = Command.titleQuotes[request[start]] ?? "'"
        guard
            let end = request.indices.last(where: { index in
                request[index] == close
                    && (request[request.index(after: index)...].first.map { " ,.?!".contains($0) } ?? true)
            }), start < end
        else { return nil }
        let value = String(request[request.index(after: start)..<end])
        guard eligibleEntry(value) else { return nil }
        let head = String(request[..<start]).trimmed.lowercased()
        var tail = request[request.index(after: end)...].lowercased()
        if let last = tail.last, ".?!".contains(last) { tail.removeLast() }
        if tail.hasSuffix(", please") { tail.removeLast(", please".count) }
        guard tail.isEmpty || tail.first == " " else { return nil }
        let after = tail.trimmed
        // The destination may precede the verb or follow the quoted text.
        let parts = head.split(separator: " ")
        guard
            let verb = parts.firstIndex(where: {
                ["enter", "insert", "put", "place", "write", "type", "key"].contains($0)
            })
        else { return nil }
        var place = after
        if verb > 0 {
            guard after.isEmpty else { return nil }
            var front = parts[..<verb]
            if front.last == "please" { front = front.dropLast() }
            place = front.joined(separator: " ")
            if place.last == "," { place.removeLast() }
        }
        var qualifier = parts[(verb + 1)...]
        if parts[verb] == "key" {
            guard qualifier.first == "in" else { return nil }
            qualifier = qualifier.dropFirst()
        }
        switch qualifier.joined(separator: " ") {
        case "", "the text", "the words", "the phrase", "the literal", "exactly", "this exact text": break
        case "the word": guard !value.contains(where: { $0.isWhitespace }) else { return nil }
        case "the number": guard value.allSatisfy(\.isNumber) else { return nil }
        default: return nil
        }
        if place == "here" || place == "right here" {
            return ["enter", "insert", "type", "key"].contains(parts[verb]) ? value : nil
        }
        guard
            fields.contains(place)
                || [
                    "at the cursor", "at my cursor", "at the caret", "at the insertion point",
                    "at the current cursor position", "where my cursor is", "where i am typing",
                    "where i'm typing", "where i’m typing",
                ].contains(place)
        else { return nil }
        return value
    }

    // Only a complete request for visible text or an explicit pointer.
    // A quoted lookup cannot fall through to a partial line or a planner.
    static func quotedPointer(_ request: String) -> String? {
        guard let start = request.firstIndex(where: { Command.titleQuotes[$0] != nil }),
            let close = Command.titleQuotes[request[start]], let end = request.lastIndex(of: close),
            start < end, request[..<start].last == " "
        else { return nil }
        let caption = String(request[start...end])
        guard let title = Command.quotedTitle(caption),
            !title.contains(where: {
                $0 != "’" && (Command.titleQuotes[$0] != nil || Command.titleQuotes.values.contains($0))
            })
        else { return nil }
        var tail = request[request.index(after: end)...].lowercased()
        if let last = tail.last, ".?!".contains(last) { tail.removeLast() }
        var head = request[..<start].lowercased().split(separator: " ").map(String.init)
        guard ["", " on screen", " on my screen", " on this screen", " on the screen"].contains(tail)
        else { return nil }
        let label = head.suffix(2) == ["the", "label"]
        if label { head.removeLast(2) }
        // OCR text alone cannot distinguish a button from a heading.
        guard let verb = head.first, ["point", "where", "which", "show", "help"].contains(verb),
            descriptors.isDisjoint(with: head),
            label || !tail.isEmpty || verb == "point" || head.contains("screen"),
            classify(head + ["@label"]) == .point
        else { return nil }
        return caption
    }

    // “The Archive” and “Archive” may be different controls. Keep a
    // capitalized article with its original spacing and require a full match.
    private static func point(_ original: [Substring], _ span: Range<Int>) -> Candidate? {
        let before = span.lowerBound - 1
        if before >= 0, original[before].lowercased() == "the", original[before].first?.isUppercase == true {
            // A role after the name may instead belong to the caption.
            // Don't shorten “The Profile tab” to either “Profile” or “The Profile”.
            if let next = original[span.upperBound...].first, descriptors.contains(next.lowercased()) {
                return nil
            }
            let quoted = "“" + text(original[before..<span.upperBound]) + "”"
            return ("Point to " + quoted, .locate(quoted, .pointer))
        }
        let label = text(original[span])
        return ("Point to " + label, .locate(label, .pointer))
    }

    private static func pointerDraft(_ words: [String], _ original: [Substring]) -> Candidate? {
        // "The Plan" and "Side Menu" must survive intact after an explicit label cue.
        if let cue = captionCue(words) {
            let title = words.index(after: cue)..<words.endIndex
            guard (1...4).contains(title.count), !words[title].contains("like"),
                words[title].allSatisfy({ $0.contains(where: { $0.isLetter || $0.isNumber }) })
            else { return nil }
            let label = text(original[title])
            return ("Point to " + label, .locate(label, .pointer))
        }
        let scope =
            words.suffix(2) == ["on", "screen"]
            ? 2
            : ["on this screen", "on the screen", "on my screen", "on this display", "on my display"]
                .contains(
                    words.suffix(3).joined(separator: " ")) ? 3 : 0
        let visible = words.dropLast(scope)
        let descriptor = descriptors.contains(visible.last ?? "")
        // "New Tab" can itself be a title. Don't silently shorten it to "New".
        let controls = LabelMap.controlTitles
        let known = (2...3).contains { controls.contains(visible.suffix($0).joined(separator: " ")) }
        if descriptor && !known, let last = visible.last, controls.contains(last) {
            let stem = visible.dropLast()
            let prefix = stem.last == "the" ? stem.dropLast() : stem
            if classify(Array(prefix) + ["@label"]) == .point {
                return point(original, (visible.count - 1)..<visible.count)
            }
        }
        // An unknown title like "Horizon Menu" might also mean the menu named "Horizon".
        if descriptor && !known && original[visible.count - 1].first?.isUppercase == true { return nil }
        let end = visible.count - (descriptor && !known ? 1 : 0)
        for length in [1, 2, 3] where end > length {
            let span = (end - length)..<end
            let slot = words[span]
            let title = slot.joined(separator: " ")
            guard let first = slot.first,
                slot.allSatisfy({ $0.contains(where: { $0.isLetter || $0.isNumber }) }),
                !slot.starts(with: ["label", "for"]), !slot.contains("marked"),
                !slot.contains("now"), !slot.dropLast().contains(where: { ["in", "on", "by"].contains($0) }),
                controls.contains(title)
                    || (!indirect.contains(first)
                        && !["red", "green", "yellow", "blue", "grey", "gray", "deleted", "selected"].contains(
                            first)
                        && !["buttons", "links", "tabs", "lines", "fields"].contains(slot.last ?? "")
                        && !slot.contains("only"))
            else { continue }
            let stem = words.prefix(span.lowerBound)
            let prefix = stem.last == "the" ? stem.dropLast() : stem
            let hasContext =
                descriptor || prefix.first == "point" || prefix.starts(with: ["where", "on"])
                || (scope > 0 && prefix.first == "where")
            let menuItem =
                slot.count > 1 && controls.contains(slot.first ?? "")
                && original[span].allSatisfy { $0.first?.isUppercase == true }
            guard
                hasContext || controls.contains(title) || menuItem
                    || ["notifications", "bold", "italic", "underline", "page layout", "zoom in", "zoom out"]
                        .contains(title),
                classify(Array(prefix) + ["@label"]) == .point
            else { continue }
            return point(original, span)
        }
        return nil
    }
}
