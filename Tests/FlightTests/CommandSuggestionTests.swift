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
        for phrase in [
            "Could you stop?", "Stop listening.", "Can you please stop?", "Stop please!", "Stop, please.",
        ] {
            #expect(Command.parse(phrase) == .stop)
            #expect(Command.suggestion(for: phrase) == nil)
        }
        #expect(Command.parse("Type Stop please!") == .act(.type("Stop please!")))
        #expect(Command.parse("Should I stop?") == .model)
        #expect(Command.parse("Type:Stop!") == .act(.type("Stop!")))
        #expect(Command.parse("Type:Hello then goodbye") == .act(.type("Hello then goodbye")))
        #expect(Command.parse("Can you type:Hi?") == .act(.type("Hi")))
    }
}

extension CommandSuggestionTests {
    @Test func argumentSpansAreCopiedExactly() {
        for (query, expected) in [
            ("Find Q4  Plan on this page", "Search for Q4  Plan"),
            ("Point at the Café  Nord button", "Point to Café  Nord"),
            ("Where is New Tab?", "Point to New Tab"),
            ("Where is the Next Tab?", "Point to Next Tab"),
            ("Where is Page Setup?", "Point to Page Setup"),
            ("Where is the Export PDF control?", "Point to Export PDF"),
            ("Bring Safari up", "Open Safari"),
            ("Start up the Safari app", "Open Safari"),
            ("Move up slightly", "Scroll up"),
            ("Go down a bit on this page", "Scroll down"),
            ("Where’s Save?", "Point to Save"),
            ("Read everything on my screen", "Read screen"),
        ] {
            #expect(Command.suggestion(for: query) == expected, "\(query)")
        }
        for misleading in [
            "bring up Safari\u{200B}", "bring\u{200D} up Safari", "Find Q4\tPlan on this page",
            "Bring Safari up and type Hello", "Scroll down a line", "Go down a folder", "Where is my laptop?",
        ] {
            #expect(Command.suggestion(for: misleading) == nil)
        }
    }
}

extension CommandSuggestionTests {
    @Test func searchSeparatesSpokenWrappersFromLiteralRequests() {
        #expect(Command.suggestion(for: "Find the word Cedar on this page") == "Search for Cedar")
        #expect(Command.suggestion(for: "Find the word Cedar Hill on this page") == nil)
        #expect(Command.parse("Search for the word Cedar") == .find("the word Cedar"))
        #expect(
            Command.parse("Type:Find the word Cedar on this page")
                == .act(.type("Find the word Cedar on this page")))
    }

    @Test func conditionalLaunchIsNeverTreatedAsAnAppName() {
        for request in ["Open Firefox after I confirm", "Launch Maps if I say yes", "Open Notes or Pages"] {
            #expect(Command.parse(request) == .model)
            #expect(Command.suggestion(for: request) == nil)
        }
        #expect(Command.parse("Open QuickTime Player") == .act(.open("QuickTime Player")))
    }
}

extension CommandSuggestionTests {
    @Test func paraphrasesNeedOneCompleteIntentAndAnUnambiguousTarget() {
        for (phrase, command) in [
            ("Can you run Notes?", "Open Notes"),
            ("Nudge up", "Scroll up"),
            ("Read the screen contents", "Read screen"),
            ("Look for One in this app", "Search for One"),
            ("Look for Index in this document", "Search for Index"),
            ("Move the view down a bit", "Scroll down"),
        ] {
            #expect(Command.suggestion(for: phrase) == command, "\(phrase)")
        }
        for phrase in [
            "Move the page down a page", "Move the page down a bit a bit",
            "Read the the text on my screen", "Nudge up five lines", "Run my work project",
            "Switch to a different tab", "Read the screen to me", "Show me how to run Notes",
            "Find the label for Save on this page", "Where can I find the label for Save button",
        ] {
            #expect(Command.suggestion(for: phrase) == nil, "\(phrase)")
        }
    }
}

extension CommandSuggestionTests {
    @Test func aTabOrMenuCanAlsoBeTheLabel() {
        for (question, title) in [
            ("Where is Tab?", "Tab"), ("Where is the menu?", "menu"),
            ("Where is Duplicate Tab?", "Duplicate Tab"), ("Where is Pin Tab?", "Pin Tab"),
            ("Where is the Main Menu?", "Main Menu"), ("Where is the File menu?", "File"),
            ("Where is Page Setup menu?", "Page Setup"),
        ] {
            #expect(Command.suggestion(for: question) == "Point to " + title, "\(question)")
        }
    }
}
