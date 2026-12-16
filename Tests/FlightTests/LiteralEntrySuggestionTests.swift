import Testing

@testable import Flight

@Suite("Editable literal entry")
struct LiteralEntrySuggestionTests {
    @Test func currentFieldAndCompleteLiteralAreRequired() throws {
        for (input, text) in [
            ("Enter ‘Blue note’ here", "Blue note"),
            ("Put «First  line!» in the active field", "First  line!"),
            ("Insert the text \"Cafe\u{301} 👋🏿\" at my cursor", "Cafe\u{301} 👋🏿"),
            ("Could you enter “don't send this?” in this text box?", "don't send this?"),
            ("Please enter 'Won’t' here, please.", "Won’t"),
            ("Place 「東京」 into the focused text field", "東京"),
            ("Insert “Stop, then press Return” here", "Stop, then press Return"),
            ("Enter “:literal” at the insertion point", ":literal"),
        ] {
            #expect(Command.parse(input) == .model)
            let draft = try #require(Command.suggestion(for: input))
            #expect(draft.utf8.elementsEqual(("Type: " + text).utf8))
            #expect(Command.parse(draft) == .act(.type(text)))
            #expect(Command.suggestion(for: draft) == nil)
        }
    }

    @Test func noEditingInstructionsOtherFieldsOrAdditionalSteps() {
        for input in [
            "Do not enter “OK” here", "Enter “A” here if ready", "Enter “OK” here and save",
            "Insert “New” in this field then press Return", "Enter “ABC” here twice",
            "Put “Report” here", "Enter “Blue”", "Enter blue here", "Put “K” in the next field",
            "Enter “A” in the name field", "Paste “K” here", "Put the clipboard here",
            "Send “Good” here", "Write something like “Good” here", "Replace this field with “A”",
            "Enter “A’ then click ’B” here", "Insert \"A' or 'B\" here", "Enter ‘A’ or ‘B’ here",
            "Enter 'unclosed here", "Enter “Wrong» here", "Insert “” here", "Enter “ x” here",
            "Enter “X ” here", "Enter “A\nB” here", "Enter “A\tB” here", "Enter “A\u{202E}B” here",
            "Insert “A\u{200B}B” here", "“Enter ‘Text’ here”",
            "Enter “" + String(repeating: "x", count: 161) + "” here",
        ] {
            #expect(Command.suggestion(for: input) == nil, "\(input)")
        }
    }

    @Test func existingTypePayloadsRemainLiteral() {
        for (input, literal) in [
            ("Type “Blue” here", "“Blue” here"),
            ("Type:Enter ‘Name’ here", "Enter ‘Name’ here"),
            ("Type: then save it", "then save it"),
        ] {
            #expect(Command.parse(input) == .act(.type(literal)))
            #expect(Command.suggestion(for: input) == nil)
        }
    }

    @MainActor @Test func assistStillRequiresReviewAndDoesNotReintroduceThePayloadIntoHistory() async throws {
        let f = FlightFixture()
        f.settings.mode = .assist
        let draft = try #require(Command.suggestion(for: "Enter “Moss  17!” here"))
        let approval = try await f.approval(draft)
        #expect(approval.kind == .action && approval.detail == Action.type("Moss  17!").summary)
        #expect(f.mac.actions.isEmpty && f.model.requests.isEmpty)
        f.runner.approve(approval)
        guard case .done = try await f.next() else {
            Issue.record("Approved text was not delivered")
            return
        }
        #expect(f.mac.actions == [.type("Moss  17!")])
        #expect(f.mac.captures.allSatisfy { !$0.image && !$0.ocr })
        #expect(!f.runner.history.joined().contains("Moss"))
    }
}
