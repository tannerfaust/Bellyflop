import Foundation

public enum FlightError: LocalizedError, Sendable, Equatable {
    case message(String)
    public var errorDescription: String? {
        switch self {
        case .message(let reason): reason
        }
    }
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    var folded: String {
        folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".?!\"“”")))
    }
}

extension Point {
    var valid: Bool { (0...1000).contains(x) && (0...1000).contains(y) }
    var label: String { "\(x), \(y)" }
}

extension Action {
    var reviewDestination: String? {
        if case .visit(let visit) = self { return visit.browser.rawValue }
        return nil
    }

    public var summary: String {
        switch self {
        case .open(let app): "Open \(app)"
        case .visit(let visit): "Open \(visit.url.absoluteString) in \(visit.browser.rawValue)"
        case .named(let step): step.summary
        case .move(let p): "Move to \(p.label)"
        case .click(let p, let count, let right):
            "\(right ? "Right-click" : count == 2 ? "Double-click" : "Click") at \(p.label)"
        case .drag(let a, let b): "Drag from \(a.label) to \(b.label)"
        case .scroll(let n, _): "Scroll \(n < 0 ? "up" : "down") \(n.magnitude) px"
        case .type(let s): "Type “\(s)”"
        case .key(let k): "Press \(k)"
        case .mark(let m): "\(m.kind.rawValue.capitalized) at \(m.start.label) \(m.text)".trimmed
        case .sketch(let marks, let caption): caption.isEmpty ? "Drew \(marks.count) marks." : caption
        case .clear: "Clear drawings"
        case .wait(let ms): "Wait \(ms) ms"
        case .answer(let s), .ask(let s): s
        }
    }
    public var controlsMac: Bool {
        switch self {
        case .open, .visit, .named, .move, .click, .drag, .scroll, .type, .key: true
        default: false
        }
    }
    public var target: Point? {
        switch self {
        case .move(let p), .click(let p, _, _), .drag(let p, _): p
        case .scroll(_, let p): p
        default: nil
        }
    }
    public func validate() throws {
        let invalid = FlightError.message("Invalid action. Check the command or try a different model.")
        if let target, !target.valid { throw invalid }
        switch self {
        case .click(_, let count, let right):
            guard (1...2).contains(count), !right || count == 1 else { throw invalid }
        case .drag(_, let end):
            guard end.valid else { throw invalid }
        case .open(let app):
            guard (1...80).contains(app.trimmed.count), !app.contains(".."),
                app.rangeOfCharacter(from: CharacterSet(charactersIn: ":/\\").union(.controlCharacters)) == nil
            else { throw invalid }
        case .scroll(let n, _):
            guard (-2400...2400).contains(n), n != 0 else { throw invalid }
        case .named(let step):
            guard (1...80).contains(step.label.trimmed.count) else { throw invalid }
            if case .enter(let entry) = step { try Action.type(entry.value).validate() }
        case .wait(let ms):
            guard (100...5000).contains(ms) else { throw invalid }
        case .type(let text):
            guard (1...4000).contains(text.utf8.count),
                text.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil
            else {
                throw FlightError.message(
                    "Type a single line up to 4,000 bytes. Press Return as a separate step.")
            }
        case .key(let k):
            let parts = k.lowercased().split(separator: "+", omittingEmptySubsequences: false)
            let modifiers = Set(["cmd", "shift", "ctrl", "alt", "option", "control"])
            let names = [
                "left", "right", "up", "down", "space", "tab", "return", "enter", "escape", "delete",
                "backspace", "home", "end", "pageup", "pagedown",
            ]
            guard let key = parts.last, (1...4).contains(parts.count),
                parts.dropLast().allSatisfy({ modifiers.contains(String($0)) }),
                names.contains(String(key))
                    || (key.count == 1 && key.first?.isASCII == true && key.first?.isLetter == true
                        || key.count == 1 && key.first?.isASCII == true && key.first?.isNumber == true)
            else { throw invalid }
        case .mark(let m):
            guard m.start.valid, m.end?.valid != false, m.text.count <= 500 else { throw invalid }
        case .sketch(let marks, let caption):
            guard (1...6).contains(marks.count), caption.count <= 1000 else { throw invalid }
            for mark in marks { try Action.mark(mark).validate() }
        case .answer(let s), .ask(let s):
            guard (1...8000).contains(s.trimmed.count) else { throw invalid }
        default: break
        }
    }
}

/// Only explicit user input passes through this grammar. OCR and model text never do.
public enum Command: Equatable, Sendable {
    case act(Action)
    case locate(String, Mark.Kind?)
    case find(String)
    case fill([FormEntry])
    case workflow([NamedStep], browser: BrowserVisit.Browser? = nil)
    case watch(String)
    case watchUntil(String)
    case edit(MarkEdit)
    case read, model, stop, clickPrevious

    public var workflowBrowser: BrowserVisit.Browser? {
        if case .workflow(_, let browser) = self { return browser }
        return nil
    }

    public var needsKeyboardTarget: Bool {
        switch self {
        case .act(.type), .act(.key), .find, .fill, .workflow: true
        default: false
        }
    }

    static func instruction(_ input: String) -> String {
        let trimmed = input.trimmed
        return trimmed.lowercased().hasPrefix("please ") ? String(trimmed.dropFirst(7)).trimmed : trimmed
    }

    private static let questionPrefixes = ["can you ", "could you ", "would you "]

    private static func refersToLabel(_ text: String) -> Bool {
        let words = text.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".?!"))
        let request = words.hasPrefix("now ") ? String(words.dropFirst(4)) : words
        return ["click it", "click that", "click that button", "click the one you showed me"].contains(request)
    }

    /// The Open picker expects the name exactly as entered. Keep punctuation,
    /// including a final question mark, until the user delimits the title.
    /// Returning nil means the user changed to another command.
    public static func literalLaunchTitle(in input: String) -> String? {
        var raw = instruction(input)
        if let prefix = questionPrefixes.first(where: { raw.lowercased().hasPrefix($0) }) {
            raw = instruction(String(raw.dropFirst(prefix.count)))
        }
        guard let verb = raw.split(maxSplits: 1, whereSeparator: { $0.isWhitespace }).first,
            ["launch", "open"].contains(verb.lowercased())
        else { return nil }
        let title = String(raw.dropFirst(verb.count)).trimmed
        return quotedTitle(title) ?? title
    }

    private static let stops: Set<String> = [
        "stop", "stop now", "stop please", "stop, please", "stop listening", "cancel",
        "bellyflop stop", "стоп", "остановись",
    ]

    /// Live may cancel from a transcript, but must never dispatch a bar command from it.
    public static func isStopPhrase(_ input: String) -> Bool {
        let text = instruction(input).folded
        if stops.contains(text) { return true }
        for prefix in questionPrefixes where text.hasPrefix(prefix) {
            return stops.contains(instruction(String(text.dropFirst(prefix.count))))
        }
        return false
    }

    /// Parse an explicit keystroke. Written and symbolic shortcuts use the
    /// same named keys and validation as any other reviewed action.
    private static func shortcut(_ input: String) -> String? {
        guard input.utf8.count <= 96, !input.contains(where: { $0.isNewline }) else { return nil }
        var chord = input.lowercased()
        if let last = chord.last, ".!?".contains(last) { chord.removeLast() }
        if chord.hasSuffix(" key") { chord.removeLast(4) }
        if chord.hasPrefix("the ") { chord.removeFirst(4) }

        let symbols: [Character: String] = ["⌘": "cmd", "⌥": "option", "⌃": "ctrl", "⇧": "shift"]
        var parts: [String] = []
        var seen = Set<String>()
        while let first = chord.first {
            let modifier: String
            if let symbol = symbols[first] {
                modifier = symbol
                chord = String(chord.dropFirst()).trimmed
                if chord.first == "+" || chord.first == "-" { chord = String(chord.dropFirst()).trimmed }
            } else if let prefix = chord.prefixMatch(
                of: /(command|cmd|shift|ctrl|control|alt|option)(?:\h*[+-]\h*|\h+)/)
            {
                modifier = prefix.1 == "command" ? "cmd" : String(prefix.1)
                chord.removeSubrange(prefix.range)
            } else {
                break
            }
            let flag = ["control": "ctrl", "alt": "option"][modifier] ?? modifier
            guard seen.insert(flag).inserted, parts.count < 3 else { return nil }
            parts.append(modifier)
        }
        let aliases = [
            "esc": "escape", "⎋": "escape", "⇥": "tab", "↵": "return", "⏎": "return",
            "page up": "pageup", "page down": "pagedown", "space bar": "space", "spacebar": "space",
            "←": "left", "→": "right", "↑": "up", "↓": "down",
            "left arrow": "left", "right arrow": "right", "up arrow": "up", "down arrow": "down",
        ]
        parts.append(aliases[chord] ?? chord)
        let key = parts.joined(separator: "+")
        return (try? Action.key(key).validate()) == nil ? nil : key
    }

    // Common spoken names also work without capitalization. A partial
    // app name must never turn into a different launch while typing.
    static let knownAppNames: Set<String> = [
        "safari", "calculator", "notes", "textedit", "finder", "calendar", "preview", "maps", "mail",
        "reminders", "messages", "music", "photos", "pages", "numbers", "keynote", "xcode", "slack",
        "firefox", "google chrome", "visual studio code", "system settings", "quicktime player",
    ]

    public static let findControlHelp = "Use “Find on page” to search here. Put app names in quotes."

    /// “Open Find Bar” can refer to a control or an app. Quoted titles
    /// and explicit Launch commands keep their exact app meaning.
    private static func describesFindControl(_ input: String) -> Bool {
        guard input.utf8.prefix(97).count <= 96 else { return false }
        var words = input.lowercased().split(whereSeparator: { $0.isWhitespace })[...]
        if words.first == "up" { words = words.dropFirst() }
        if words.first == "the" { words = words.dropFirst() }
        let punctuation = CharacterSet(charactersIn: ".,?!")
        if words.last?.trimmingCharacters(in: punctuation) == "please" { words = words.dropLast() }
        guard words.count == 2, words.first == "find" || words.first == "search", let last = words.last
        else { return false }
        return ["bar", "box", "panel", "dialog", "field", "window"].contains(
            last.trimmingCharacters(in: punctuation))
    }

    /// Separate a named application from an object, condition or time.
    private static func launchName(_ input: String) -> String? {
        guard input.count <= 75, !input.contains(where: { $0.isNewline }) else { return nil }
        var name = input
        if let last = name.last, ".?!".contains(last) { name.removeLast() }
        for suffix in [", please", " please"] where name.lowercased().hasSuffix(suffix) {
            name = String(name.dropLast(suffix.count)).trimmed
            break
        }
        var onMac = false
        for suffix in [" on my computer", " on my mac"] where name.lowercased().hasSuffix(suffix) {
            name = String(name.dropLast(suffix.count)).trimmed
            onMac = true
            break
        }
        // A single quoted title bypasses aliases and grammar, never the
        // exact installed-app lookup. A period may be part of a bundle
        // name like draw.io, but ".app" would be stripped by the resolver.
        if let title = quotedTitle(name) {
            guard !title.hasPrefix("."), !title.hasSuffix("."), !title.lowercased().hasSuffix(".app"),
                (try? Action.open(title).validate()) != nil
            else { return nil }
            return title
        }
        // Preserve titles like “Up Next” and “The Ledger”.
        if name.hasPrefix("up ") { name = String(name.dropFirst(3)).trimmed }
        let words = name.lowercased().split(whereSeparator: { $0.isWhitespace })
        guard let first = words.first, let last = words.last,
            !first.allSatisfy(\.isNumber),
            !name.contains(where: { ".,:/\\;?!".contains($0) || titleQuotes[$0] != nil || "”»」』".contains($0) }
            ),
            ![
                "a", "an", "that", "this", "these", "those", "it", "them", "another",
                "no", "none", "nothing", "neither", "all", "both", "every", "any", "everything",
                "zero", "anything", "selected", "marked", "highlighted", "remaining",
                "recent", "latest", "newest", "last", "previous", "current", "next",
            ].contains(first),
            !["again", "tomorrow", "later", "tonight", "instead", "nothing", "everything"].contains(last),
            !words.contains(where: {
                [
                    "and", "or", "if", "then", "when", "unless", "after", "before", "until", "once",
                    "not", "never", "except", "but", "without", "instead", "don't", "don’t",
                ].contains($0)
            })
        else { return nil }
        let phrase = words.joined(separator: " ")
        if phrase.hasPrefix("one of ") || phrase.contains(" in ") || phrase.contains(" at ") { return nil }
        // A selection, a set of files or a relative reference is not an app title.
        let object = last.hasSuffix("s") ? last.dropLast() : last
        if [
            "my", "the", "your", "new", "other",
        ].contains(first),
            [
                "one", "app", "application", "link", "file", "folder", "document", "tab", "window",
                "page", "browser", "website", "item", "selection", "attachment", "bookmark",
            ].contains(object),
            phrase != "the safari browser", phrase != "the safari app"
        {
            return nil
        }
        switch phrase {
        case "safari browser", "safari app", "apple safari", "the safari browser", "the safari app":
            return "Safari"
        case "the calculator", "the notes":
            if onMac && name.hasPrefix("the ") { return String(name.dropFirst(4)) }
        default: break
        }
        // One capital or digit in a description like “my last 2 receipts”
        // isn't enough. Require a whole title or an explicitly quoted name.
        if words.count > 1, !knownAppNames.contains(phrase) {
            for (index, part) in name.split(whereSeparator: { $0.isWhitespace }).enumerated() {
                if index == 0 && part == "the" { continue }
                if index > 0 && index < words.count - 1 && ["of", "the", "for"].contains(part) { continue }
                if index > 0 && part.allSatisfy(\.isNumber) { continue }
                guard part.contains(where: { $0.isUppercase || ($0.isLetter && !$0.isLowercase) })
                else { return nil }
            }
        }
        return name
    }

    /// A standalone quoted example is data even when a planner is available.
    public static func isQuotedExample(_ input: String) -> Bool {
        var value = instruction(input)
        if let last = value.last, ".!?".contains(last) { value.removeLast() }
        guard value.count >= 2, let first = value.first, let last = value.last else { return false }
        // Unsupported delimiters must not send a standalone example to a planner.
        return first.unicodeScalars.first?.properties.isQuotationMark == true
            && last.unicodeScalars.first?.properties.isQuotationMark == true
    }

    public static func parse(_ input: String) -> Command {
        var raw = instruction(input)
        // A question mark belongs to the request only for a polite wrapper.
        // Explicit "Type …" preserves the payload, including punctuation.
        if let prefix = questionPrefixes.first(where: {
            raw.lowercased().hasPrefix($0)
        }) {
            var request = instruction(String(raw.dropFirst(prefix.count)))
            if request.last == "?" { request.removeLast() }
            if stops.contains(request.folded) { return .stop }
            if refersToLabel(request) { return .clickPrevious }
            if let location = quotedLocation(request) { return location }
            if ["open ", "launch ", "type ", "type:", "search ", "scroll ", "press ", "hit "].contains(where: {
                request.lowercased().hasPrefix($0)
            }) {
                raw = request.trimmed
            }
        }
        if let visit = BrowserVisit.parse(raw) { return .act(.visit(visit)) }
        if raw.utf8.prefix(2051).count <= 2050,
            let parts = raw.wholeMatch(
                of:
                    #/(?i)(?:can you |could you |would you )?(?:in|on) ((?:apple |google |microsoft |mozilla )?[a-z]+|brave browser)[,:]? (.+)/#
            ),
            let browser = BrowserVisit.Browser(String(parts.1).lowercased())
        {
            var body = instruction(String(parts.2))
            if body.last == "?" { body.removeLast() }
            if let steps = NamedStep.parse(body) { return .workflow(steps, browser: browser) }
        }
        if let form = FormEntry.command(raw) { return form }
        if let steps = NamedStep.parse(raw) { return .workflow(steps) }
        let s = raw.folded
        if stops.contains(s) { return .stop }
        // Folding removes quotes around labels. It must not turn a quoted
        // example into an instruction to scroll, read or clear the screen.
        if let first = raw.first, "\"“”".contains(first) { return .model }
        if raw.lowercased().hasPrefix("find:") {
            let literal = String(raw.dropFirst(5)).trimmed
            return literal.isEmpty ? .model : .find(literal)
        }
        if ["clear", "clear marks", "clear drawings", "clear annotations", "clear the screen", "clear notes"]
            .contains(s)
        {
            return .act(.clear)
        }
        if let edit = MarkEdit.parse(s) { return .edit(edit) }
        if ["help", "commands", "?"].contains(raw.lowercased()) { return .act(.answer(help)) }
        if let answer = Arithmetic.answer(raw) { return .act(.answer(answer)) }
        if ["read screen", "read the screen"].contains(s) { return .read }
        if s == "scroll down" || s == "scroll up" {
            return .act(.scroll(s == "scroll down" ? 540 : -540, at: nil))
        }
        if let move = raw.lowercased().wholeMatch(
            of:
                #/scroll (up|down) (?:(a little|a bit|slightly)|([1-9][0-9]{0,3}) ?(?:px|pixels?))(?: please)?[.?!]?/#
        ) {
            let pixels = move.3.flatMap { Int($0) } ?? 180
            guard pixels <= 2400 else { return .act(.answer("Scroll between 1 and 2,400 pixels at a time.")) }
            return .act(.scroll(move.1 == "down" ? pixels : -pixels, at: nil))
        }
        func tail(_ prefix: String) -> String? {
            guard raw.lowercased().hasPrefix(prefix) else { return nil }
            let value = String(raw.dropFirst(prefix.count)).trimmed
            return value.isEmpty ? nil : value
        }
        if ["open find", "find on page", "open search"].contains(s) { return .act(.key("cmd+f")) }
        // launchName rejects sequences but allows “then” inside a single quoted title.
        let opening = tail("open ")
        if let opening, describesFindControl(opening) { return .act(.answer(findControlHelp)) }
        if let t = opening ?? tail("launch "), let name = launchName(t) {
            return .act(.open(name))
        }
        if let location = quotedLocation(raw) { return location }
        if s.contains(" then "), !s.hasPrefix("type "), !s.hasPrefix("type:"), !s.hasPrefix("note ") {
            return .model
        }
        for (prefix, kind) in [
            ("point to ", Mark.Kind.pointer), ("show me where ", .pointer), ("circle ", .circle),
            ("box ", .box),
        ] {
            if raw.lowercased().hasPrefix(prefix) {
                let label = String(raw.dropFirst(prefix.count)).trimmed
                if prefix == "show me where " {
                    let question = label.trimmingCharacters(in: CharacterSet(charactersIn: ".?!"))
                    if question.lowercased().hasSuffix(" is") {
                        return .locate(String(question.dropLast(3)).trimmed, .pointer)
                    }
                }
                return .locate(label, kind)
            }
        }
        for prefix in ["search this page for ", "search this app for ", "search for ", "find on page "] {
            if let query = tail(prefix), !query.lowercased().contains(" and ") {
                return .find(query)
            }
        }
        if let t = tail("watch until ") ?? tail("tell me when ") { return .watchUntil(t) }
        if let t = tail("watch for ") { return .watch(t) }
        if refersToLabel(raw) { return .clickPrevious }
        if let t = tail("click ") { return .locate(t, nil) }
        if let t = tail("type ") ?? tail("type:") { return .act(.type(t)) }
        if let t = tail("press ") ?? tail("hit "), let key = shortcut(t) {
            return .act(.key(key))
        }
        if let t = tail("note ") { return .act(.mark(Mark(.note, at: Point(500, 300), text: t))) }
        if ["point here", "show pointer"].contains(s) {
            return .act(.mark(Mark(.pointer, at: Point(500, 500))))
        }
        return .model
    }

    public static let help = """
        Try “Open Safari”, “Scroll down”, “Search this page for Coral” or “Type hello”.
        Find labels with “Point to File”, “Circle Edit”, “Click Search”, “Watch for Ready” or “Read screen”. Ask a model to “Watch until the progress bar is full”.
        Try “Note hello”, “Make the text larger”, “Make the background red”, “Remove last drawing” or “Clear drawings”.
        """
}

public struct LabelMap: Sendable {
    static let controlTitles: Set<String> = [
        "save", "save as", "cancel", "done", "apply", "edit", "file", "view", "help", "search",
        "open", "settings", "preferences", "share", "send", "export", "print", "continue", "ok",
        "next", "back", "close", "add", "sign in", "download", "undo", "redo", "copy", "paste",
        "import", "new tab", "next tab", "previous tab", "close tab", "new folder", "page setup",
        "new window", "open file", "copy link", "select all", "select", "delete", "rename",
        "tab", "menu", "duplicate tab", "pin tab", "main menu",
    ]

    public struct Entry: Sendable, Equatable {
        public let center: Point
        public let text: String
    }
    public let entries: [Entry]

    public init(_ ocr: String) {
        entries = ocr.split(separator: "\n").compactMap { line in
            guard line.first == "[", let end = line.firstIndex(of: "]") else { return nil }
            let pair = line[..<end].dropFirst().split(separator: ",", omittingEmptySubsequences: false)
            guard pair.count == 2, let x = Int(String(pair[0]).trimmed), let y = Int(String(pair[1]).trimmed),
                Point(x, y).valid
            else { return nil }
            let text = String(line[line.index(after: end)...]).trimmed
            return text.isEmpty ? nil : Entry(center: Point(x, y), text: text)
        }
    }
    public func matches(_ query: String, exact: Bool) -> [Entry] {
        let folded = query.folded
        guard let first = folded.unicodeScalars.first else { return [] }
        // Click and Watch require the original full-line comparison.
        if exact { return entries.filter { $0.text.folded == folded } }

        // Compare layout within a row. Treat hyphens and apostrophes as
        // typography only between letters, keeping standalone symbols literal.
        let hasSpaces = folded.contains(where: \.isWhitespace)
        let wordPunctuation = folded.contains(#/\p{L}[-'’‐‑]\p{L}/#)
        func guideText(_ text: String) -> String {
            let spaced =
                hasSpaces
                ? text.split(whereSeparator: { $0.isWhitespace && !$0.isNewline }).joined(separator: " ")
                : text
            guard wordPunctuation, spaced.contains(where: { $0 == "’" || $0 == "‐" || $0 == "‑" }) else {
                return spaced
            }
            return spaced.replacing(#/(\p{L})([’‐‑])(?=\p{L})/#) { "\($0.1)" + ($0.2 == "’" ? "'" : "-") }
        }

        // Keep literal prefixes and symbol searches. A typography-only match
        // must end cleanly to avoid New Tab in New Table or Version 2 in Version 2.1.
        let startsWord = CharacterSet.letters.contains(first) || CharacterSet.decimalDigits.contains(first)
        enum Ending { case prefix, word, phrase }
        func contains(_ label: String, _ q: String, ending: Ending) -> Bool {
            guard label.contains(q) else { return false }
            guard startsWord else { return ending == .prefix }
            func matches(at start: String.Index) -> Bool {
                let suffix = label[start...]
                guard suffix.hasPrefix(q) else { return false }
                if ending == .prefix { return true }
                let rest = suffix.dropFirst(q.count)
                guard let next = rest.first else { return true }
                if ending == .word { return !next.isLetter && !next.isNumber && next != "_" }
                return rest == "…" || next.isWhitespace
            }
            if matches(at: label.startIndex) { return true }
            var matched = false
            label.enumerateSubstrings(in: label.startIndex..., options: [.byWords, .substringNotRequired]) {
                _, word, _, stop in
                matched = matches(at: word.lowerBound)
                stop = matched
            }
            return matched
        }

        let q = guideText(folded)
        let knownControl = Self.controlTitles.contains(q)
        var titles: [Entry] = []
        var full: [Entry] = []
        var partial: [Entry] = []
        for entry in entries {
            let raw = entry.text.folded
            let label = guideText(raw)
            if label == q {
                full.append(entry)
                titles.append(entry)
                continue
            }
            // Menu typography can conflict with a plain heading. Keep these
            // rows only as reasons to refuse an otherwise unique full match.
            if knownControl, label.hasPrefix(q), label.hasSuffix("…") || label.contains("⌘") {
                var suffix = label.dropFirst(q.count)
                // Folding strips punctuation even when it names a key, as in “Help ⌘?”.
                if suffix.last == "⌘", let key = entry.text.last, ".?!".contains(key) { suffix.append(key) }
                if suffix.wholeMatch(of: /\h*…/) != nil
                    || suffix.wholeMatch(of: /\h*(?:(?:…|\.{3})\h*)?(?:[⌃⌥⇧]\h*){0,3}⌘\h*\S/) != nil
                {
                    titles.append(entry)
                }
            }
            if full.isEmpty,
                contains(raw, folded, ending: .prefix)
                    || ((raw != label || folded != q) && contains(label, q, ending: .phrase))
            {
                partial.append(entry)
            }
        }
        if !full.isEmpty { return full.count == 1 ? titles : full }
        // Refuse a lone misleading completion like Tab → Table. Removing
        // candidates from an ambiguous list could select the wrong row.
        if partial.count == 1, let only = partial.first,
            knownControl || q.hasSuffix(" tab") || q.hasSuffix(" menu"),
            !contains(guideText(only.text.folded), q, ending: .word)
        {
            return []
        }
        return partial
    }
    func nearest(_ p: Point) -> String {
        func distance(_ entry: Entry) -> Int {
            let x = entry.center.x - p.x
            let y = entry.center.y - p.y
            return x * x + y * y
        }
        return entries.filter { abs($0.center.x - p.x) < 30 && abs($0.center.y - p.y) < 18 }
            .min { distance($0) < distance($1) }?.text ?? ""
    }
}
