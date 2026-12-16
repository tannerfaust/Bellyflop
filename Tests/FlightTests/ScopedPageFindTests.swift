import Testing

@testable import Flight

@Suite("Scoped editable Find")
struct ScopedPageFindTests {
    @Test func completeRequestsPreserveTheLiteral() throws {
        for (input, value) in [
            ("Find on this page Dune  65", "Dune  65"),
            ("Find the words noble  fir on this page", "noble  fir"),
            ("On this page, find the words pine ridge", "pine ridge"),
            ("Can you find on this page “Cafe\u{301}  № 3.”?", "Cafe\u{301}  № 3."),
            ("Find \"Wait, then press Return!\" in the active app", "Wait, then press Return!"),
            ("Find the words “red forest trail” on this page", "red forest trail"),
            ("In this app find «x / y?»", "x / y?"),
            ("Find “on this page” in this window", "on this page"),
        ] {
            #expect(Command.parse(input) == .model)
            let draft = try #require(Command.suggestion(for: input))
            #expect(draft.utf8.elementsEqual(("Find: " + value).utf8))
            #expect(Command.parse(draft) == .find(value))
            #expect(Command.suggestion(for: draft) == nil)
        }
    }

    @Test func declineDescriptionsIncompleteFramesAndMixedRequests() {
        for input in [
            "Find the words used most frequently in this document", "Find the words used often in this app",
            "Find on this page Unread Messages", "Find the words sorted alphabetically in this app",
            "Find the words spelled incorrectly in this document", "Find on this page Blue Search Web",
            "Find spelling mistakes in this document", "Search the current page for phone numbers",
            "Look for Broken Links on this page", "Find on this page 5 alternatives",
            "Find the words you changed on this page", "Find the words that rhyme with Fir in this app",
            "Find the words Fir", "Find on this page", "Find “Fir” in another app",
            "Find “Fir” on this page then scroll", "Find the words Fir if-ready on this page",
            "Find on this page Fir!", "Find on this page Fir please", "Find on this page “ Fir”",
            "Find “Fir” or “Pine” on this page", "Find “Fir\" and \"Pine” on this page",
            "Find “Fir\u{200B}” in this app", "Find on this page “A\nB”",
            "Find on this page the words Seed launch Maps", "“Find on this page Dune”",
            "How do I find “Fir” in the current app?", "Do not find on this page Dune",
        ] {
            #expect(Command.suggestion(for: input) == nil, "\(input)")
        }
    }

    @Test func directCommandsAndExamplesStayIntact() {
        for (input, expected): (String, Command) in [
            ("Find: then scroll", .find("then scroll")),
            ("Search for the words glow", .find("the words glow")),
            ("Type:Find on this page Dune", .act(.type("Find on this page Dune"))),
            ("Click “Find”", .locate("“Find”", nil)),
            ("“Find on this page Dune”", .model),
        ] {
            #expect(Command.parse(input) == expected)
            #expect(Command.suggestion(for: input) == nil)
        }
        #expect(Command.isQuotedExample("“Find on this page Dune”"))
        #expect(Command.suggestion(for: "Find the word fern on this page") == "Search for fern")
    }

    @MainActor @Test func acceptedEditNeedsBothApprovalsAndANewField() async throws {
        let f = FlightFixture()
        let draft = try #require(Command.suggestion(for: "Find “Two  words!” in the active app"))
        f.mac.labels = "[70,40] Two  words!"
        f.mac.findField = Observation(
            app: "Editor", pid: 42, displayID: 7, jpeg: nil, text: "Find field", secure: false)
        let shortcut = try await f.approval(draft)
        #expect(f.mac.actions.isEmpty)
        f.runner.approve(shortcut)
        let typing = try await f.approval()
        #expect(f.mac.actions == [.key("cmd+f")])
        f.runner.approve(typing)
        guard case .done = try await f.next() else {
            Issue.record("Find did not finish")
            return
        }
        #expect(f.mac.actions == [.key("cmd+f"), .type("Two  words!")])
        #expect(f.mac.performedOn.last?.text == "Find field")
        #expect(f.model.requests.isEmpty)
    }
}
