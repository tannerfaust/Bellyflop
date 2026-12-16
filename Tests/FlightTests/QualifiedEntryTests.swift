import Flight
import Testing

struct QualifiedEntryTests {
    @Test func preserveTheExactQuotedValueInEitherOrder() throws {
        for (request, expected) in [
            ("At my cursor, enter the phrase “Don’t send!”", "Don’t send!"),
            ("Into this text box, please type «A  🧩 B»", "A  🧩 B"),
            ("Please enter the number “74” here", "74"),
            ("Insert the words 'Cafe\u{301} plan' where I'm typing", "Cafe\u{301} plan"),
            ("Insert ‘Maya’s note’ where I’m typing", "Maya’s note"),
            ("Key in “Stop” at the caret", "Stop"),
            ("In the current field write the text “Open Notes”", "Open Notes"),
        ] {
            #expect(Command.parse(request) == .model)
            let draft = try #require(Command.suggestion(for: request))
            #expect(draft.utf8.elementsEqual(("Type: " + expected).utf8))
            #expect(Command.parse(draft) == .act(.type(expected)))
            #expect(Command.suggestion(for: draft) == nil)
        }
    }

    @Test func refuseAmbiguousOrSensitiveEditsAndKeepExplicitTypeLiteral() {
        for request in [
            "At the cursor, enter “A” and send", "Where I am typing, do not write “A”",
            "In the active input field type “yes” if available", "In this field type “ok”, said Ada",
            "In this field type the word “two words”", "Insert “Tom” in the next input field",
            "Write something like “April” where I am typing", "In this field, type “A” or “B”",
            "Please enter the password “fictional” here", "Enter “PIN 0021” here",
            "In this field enter “token=demo”", "Insert “123456” here", "Enter “＝5+6” here",
            "At the insertion point, type “@SUM(A1)”", "In this field type: send a reply",
        ] {
            #expect(Command.suggestion(for: request) == nil, "\(request)")
        }
        #expect(Command.parse("Type “A” here") == .act(.type("“A” here")))
        #expect(Command.parse("Type: =3+4") == .act(.type("=3+4")))
    }
}
