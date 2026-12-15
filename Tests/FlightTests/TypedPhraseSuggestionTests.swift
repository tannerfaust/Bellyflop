import Flight
import Testing

@Suite("Single-task editable commands")
struct TypedPhraseSuggestionTests {
    @Test func slotsAndScopeSurviveReparse() throws {
        let cases = [
            ("I want to open QuickTime Player", "Open QuickTime Player"),
            ("Could we switch over to Slack?", "Open Slack"),
            ("Put Google Chrome in front", "Open Google Chrome"),
            ("Scroll this document down a little", "Scroll down"),
            ("Can we slide up slightly?", "Scroll up"),
            ("Just a bit farther down on this page", "Scroll down"),
            ("Tell me where the Print  Jobs button is", "Point to Print  Jobs"),
            ("Which button says Café Nord?", "Point to Café Nord"),
            ("Which button says Billing  Tab?", "Point to Billing  Tab"),
            ("Show me which button says The Report", "Point to The Report"),
            ("Which button says File Menu?", "Point to File Menu"),
            ("Which part of this screen says Send Link?", "Point to Send Link"),
            ("Point out Shipping terms", "Point to Shipping terms"),
            ("Read the text on this monitor", "Read screen"),
            ("Show me all text on this display", "Read screen"),
            ("What words are visible on the screen?", "Read screen"),
            ("Can you search the current page for Q2  Café?", "Search for Q2  Café"),
            ("Find Build-318 in the active app", "Search for Build-318"),
            ("Look for Key Dates in the current document", "Search for Key Dates"),
        ]
        for (request, expected) in cases {
            #expect(Command.parse(request) == .model)
            let draft = try #require(Command.suggestion(for: request), "\(request)")
            #expect(draft.utf8.elementsEqual(expected.utf8), "\(request)")
            #expect(Command.parse(draft) == Command.parse(expected))
            #expect(Command.suggestion(for: draft) == nil)
        }
    }

    @Test func declineAmbiguousScopeTargetsAndEffects() {
        for text in [
            "Find Iris in Finder on this page", "Locate a link on this page",
            "Find every mistake on this page", "Find the third instance of Indigo on this page",
            "Find Indigo twice on this page", "Search the current page for Indigo pending approval",
            "Search the current page for Indigo!", "Which button says Save for me?",
            "Find Indigo if-ready on this page", "Locate Save button on this page",
            "Point at Save when-ready", "Point out what changed", "Where is the third tab?",
            "Show me the current time on screen", "Point at the red button", "Point at 2 buttons",
            "Find Indigo", "Find a synonym for Indigo on this page", "Find Indigo when ready in this app",
            "Find the definition of Iris in this document", "Find Indigo plus send it on this page",
            "Find out why it failed on this page", "Find red followed by blue on this page",
            "Search the current page for “send”", "Search the current page for a link to Maps",
            "Move the page down a page", "Scroll the document down five lines", "Shift the selection up",
            "Scroll up 2", "Go three pages down", "Move up a bit twice", "Move up the deadline",
            "Where is Lisbon?", "Where can I find my keys?", "Read my monitor aloud",
            "Read just the third line on my screen", "Tell me what this screen means",
            "Put Finder in front if possible", "Never start Mail", "Start Maps once I confirm",
            "Launch Slack then open Photos", "Show me the Mail icon and click it", "Quote ‘open Notes’",
            "Stop", "Type:Find Indigo in this app", "Open Safari", "Search for the word Iris",
        ] {
            #expect(Command.suggestion(for: text) == nil, "\(text)")
        }
    }
}
