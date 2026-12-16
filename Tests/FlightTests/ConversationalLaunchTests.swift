import Flight
import Testing

struct ConversationalLaunchTests {
    @Test func ambiguousFindControlsDoNotLaunchAppsOrPressKeys() {
        for input in [
            "Open Find Bar", "Open the Find Box", "Open Find Panel", "Open Find Dialog",
            "Open search bar", "Open the search field.", "Could you open the Find bar?",
            "Open the find window", "Open Search Bar, please", "Open up Find Bar",
        ] {
            guard case .act(.answer(let message)) = Command.parse(input) else {
                Issue.record("Expected a local clarification for \(input)")
                continue
            }
            #expect(message.contains("Find on page") && message.contains("quotes"))
        }
        #expect(Command.parse("Open “Find Bar”") == .act(.open("Find Bar")))
        #expect(Command.parse("Open «Search Bar».") == .act(.open("Search Bar")))
        #expect(Command.parse("Launch Find Panel") == .act(.open("Find Panel")))
        #expect(Command.parse("Open Finder") == .act(.open("Finder")))
        #expect(Command.parse("Find on page") == .act(.key("cmd+f")))
        #expect(Command.parse("Type: Open Find Bar") == .act(.type("Open Find Bar")))
    }

    @Test func launchEditsRetainOneExactNamedApp() throws {
        for (request, name) in [
            ("Bring up The  Notes", "The  Notes"),
            ("Switch to The Calendar", "The Calendar"),
            ("Could you start the app called “The Harbor”?", "The Harbor"),
            ("Bring the “Cafe\u{301}  Studio” application to the front", "Cafe\u{301}  Studio"),
            ("Switch me to the app named «Find»", "Find"),
            ("Get the application 「Nora’s Palette!」 running", "Nora’s Palette!"),
            ("Open the app named \"Then and Now\"", "Then and Now"),
            ("Start up the Safari app", "Safari"),
        ] {
            #expect(Command.parse(request) == .model)
            let draft = try #require(Command.suggestion(for: request), "\(request)")
            #expect(Command.literalLaunchTitle(in: draft)?.utf8.elementsEqual(name.utf8) == true)
            guard case .act(.open(let parsed)) = Command.parse(draft) else {
                Issue.record("Invalid draft \(draft)")
                continue
            }
            #expect(parsed.utf8.elementsEqual(name.utf8))
            #expect(Command.suggestion(for: draft) == nil)
        }
    }

    @Test func abstainOnAmbiguousTargetsOrAdditionalInstructions() {
        for request in [
            "Switch to “Invoice”", "Bring up the window named “Office”",
            "Show me the app named “Office”", "Bring up the app called Bright Tomorrow",
            "Open the app called “last\u{a0}used”", "Get the app named “The Selected Files” running",
            "Bring up the app called “Budget.pdf”", "Start the “../Name” app",
            "Switch to the app “The other one”", "Bring up the app “The Current Document”",
            "Bring up the “Front” app then open my mail", "Bring up the app “Left” or “Right”",
            "Bring up the app “'A' or 'B'”", "Never switch to the app called “Sun”",
            "Launch the app called “Moon” when ready", "Start the app “Moon” in the background",
            "Open the app “Sp\u{200b}ace”", "Start the app named “ A”", "Start the app named “A\"",
        ] {
            #expect(Command.suggestion(for: request) == nil, "\(request)")
        }
    }

    @Test func directCommandsStayDirect() {
        #expect(Command.parse("Open Find") == .act(.key("cmd+f")))
        #expect(Command.parse("Launch “Find”") == .act(.open("Find")))
        for input in [
            "Open Search", "Open The Notes", "Launch “Budget.app”", "Stop", "Type:Start the app “One”",
        ] {
            #expect(Command.suggestion(for: input) == nil)
        }
    }
}
