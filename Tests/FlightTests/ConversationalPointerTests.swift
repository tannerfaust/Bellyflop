import Testing

@testable import Flight

@Suite("Editable exact pointers")
struct ConversationalPointerTests {
    @Test func preserveTheFullCaptionAndItsPunctuation() throws {
        for (request, quoted) in [
            ("Could you point me to “The  Lake”?", "“The  Lake”"),
            ("Which part of my screen says «Start, then Stop»?", "«Start, then Stop»"),
            ("Where can I see \"Café?\" on this screen?", "\"Café?\""),
            ("Please help me find the label 「the guide」", "「the guide」"),
            ("Point me at “Cafe\u{301} /  2”", "“Cafe\u{301} /  2”"),
            ("Where on the screen is The  Dock?", "“The  Dock”"),
            ("Point me to The Record", "“The Record”"),
        ] {
            #expect(Command.parse(request) == .model)
            let draft = try #require(Command.suggestion(for: request))
            #expect(draft.utf8.elementsEqual(("Point to " + quoted).utf8))
            #expect(Command.parse(draft) == .locate(quoted, .pointer))
            #expect(Command.suggestion(for: draft) == nil)
        }
    }

    @Test func keepRolesConditionsAndOtherOperationsOut() {
        for request in [
            "Where is The  Dock button?", "Where on my screen is The Print menu?",
            "Help me find the button called “Send”", "Point out the “Save” menu item",
            "Which button says “Next” on this screen?", "Please flag “Notes” on screen",
            "Where can I find “Rivers”?", "Where on my screen is “Blue” after I open Help?",
            "Can you point me to “Home” then click?", "Don’t point me to “Home”",
            "Point me to “Go” or “Stop”", "Point me to \"Home”", "Point out “ Last”",
            "Point me to “North\u{200B}East”", "“Point me to ‘Archive’”", "Type:Point out “Here”",
        ] {
            #expect(Command.suggestion(for: request) == nil, "\(request)")
        }
        let direct = "Where is a field that says “Country”?"
        #expect(Command.parse(direct) == .locate("“Country”", .pointer))
        #expect(Command.suggestion(for: direct) == nil)
        #expect(Command.suggestion(for: "Where is the Save button?") == "Point to Save")
    }

    @MainActor @Test func fullCaptionWinsOverTheShortNameAndTheRequestInProse() async throws {
        let f = FlightFixture()
        f.settings.mode = .guide
        f.settings.sight = .text
        f.mac.labels = "[21,52] North\n[99,12] Go to The North\n[237,95] The North"
        let draft = try #require(Command.suggestion(for: "Where on my screen is The North?"))
        #expect(try await f.next(draft) == .done("Found “The North”."))
        #expect(f.mac.actions == [.mark(Mark(.pointer, at: Point(237, 95), text: "The North"))])
        #expect(f.mac.captures.count == 1 && f.model.requests.isEmpty)
    }

    @MainActor @Test func directGuideLookupStillUsesTheOriginalCaption() async throws {
        let f = FlightFixture()
        f.settings.sight = .text
        f.mac.labels = "[176,72] The Compass"
        _ = try await f.next("Show me where The Compass tab is")
        #expect(f.mac.actions == [.mark(Mark(.pointer, at: Point(176, 72), text: "The Compass"))])
        #expect(f.mac.captures.count == 1 && f.model.requests.isEmpty)
    }

    @MainActor @Test func missingDuplicateAndOverlappingCaptionsStopLocally() async throws {
        let draft = try #require(Command.suggestion(for: "Where on my screen is “Add Item”?"))
        for rows in [
            "[15,34] Add Items\n[66,20] Use Add Item to start",
            "[31,46] Add Item\n[13,19] Add Item",
            "[85,41] Add Item\n[85,41] Title",
        ] {
            let f = FlightFixture()
            f.settings.sight = .text
            f.settings.destination = "planner.invalid"
            f.mac.labels = rows
            _ = try await f.failure(draft)
            #expect(f.mac.actions.isEmpty && f.model.requests.isEmpty && f.mac.captures.count == 1)
        }
    }
}
