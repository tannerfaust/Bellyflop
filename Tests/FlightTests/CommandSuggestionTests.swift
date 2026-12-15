import Flight
import Testing

struct CommandSuggestionTests {
    @Test func scrollingHintsProduceEditableCommandsAndLeaveTheOriginalAlone() {
        #expect(Command.parse("Move down a bit") == .model)
        #expect(Command.suggestion(for: "Move down a bit") == "Scroll down")
        #expect(Command.suggestion(for: "Could you go up a little?") == "Scroll up")
        for query in ["Scroll down", "Type move down a bit", "Stop", "Don't go up", "go up and down"] {
            #expect(Command.suggestion(for: query) == nil)
        }
    }
}

extension CommandSuggestionTests {
    @Test func aDraftPreservesTheTargetAndUsesTheExistingParser() {
        let cases: [(String, String, Command)] = [
            ("Bring up Safari", "Open Safari", .act(.open("Safari"))),
            ("Could you please switch to TextEdit?", "Open TextEdit", .act(.open("TextEdit"))),
            ("Where is Save?", "Point to Save", .locate("Save", .pointer)),
            ("Point at the Übernehmen button", "Point to Übernehmen", .locate("Übernehmen", .pointer)),
            ("Find Café 42 on this page", "Search for Café 42", .find("Café 42")),
            ("Read the text on my screen", "Read screen", .read),
        ]
        for (phrase, draft, command) in cases {
            #expect(Command.parse(phrase) == .model)
            #expect(Command.suggestion(for: phrase) == draft)
            #expect(Command.parse(draft) == command)
            #expect(Command.suggestion(for: draft) == nil)
        }
    }

    @Test func abstainsInsteadOfInventingAnActionOrRewritingAQuote() {
        for phrase in [
            "Bring up Safari and scroll down", "bring up Safari history", "bring up Safari if it's safe",
            "do not bring up Safari", "never switch to Notes", "write Bring up Safari",
            "explain ‘move down a bit’", "move the image down a bit", "Go up two folders",
            "Where is Save stored?", "Where is London?", "Read the text on my screen aloud",
            "find my file", "What happens when I bring up Safari?", "Bring up\nSafari",
            "Where is the Save or Cancel button?", "go up — no, down", "Bring up Safar", "Find  on this page",
            String(repeating: "go ", count: 900) + "down",
        ] {
            #expect(Command.suggestion(for: phrase) == nil, "\(phrase)")
        }
    }
}

extension CommandSuggestionTests {
    @Test func directPointerQuestionsKeepLiteralCommandsIntact() {
        #expect(Command.parse("Show me where Save is") == .locate("Save", .pointer))
        #expect(Command.parse("Show me where Save As is?") == .locate("Save As", .pointer))
        #expect(Command.parse("Point to What is") == .locate("What is", .pointer))
        #expect(Command.parse("Show me where Settings") == .locate("Settings", .pointer))
        #expect(Command.parse("Type show me where Save is") == .act(.type("show me where Save is")))
    }

    @Test func stopRequestsNeverNeedAPlanner() {
        for phrase in ["Could you stop?", "Stop listening.", "Can you please stop?", "Stop please!"] {
            #expect(Command.parse(phrase) == .stop)
            #expect(Command.suggestion(for: phrase) == nil)
        }
        #expect(Command.parse("Type Stop please!") == .act(.type("Stop please!")))
        #expect(Command.parse("Should I stop?") == .model)
    }
}
