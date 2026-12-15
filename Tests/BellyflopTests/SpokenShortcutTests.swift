import Flight
import Testing

@testable import Bellyflop

@MainActor struct SpokenShortcutTests {
    @Test func endOfUtteranceOnlyRemovesSpokenWrappers() {
        let samples = [
            ("Type the word hello.", "Type hello"),
            ("Please type the word “hello”.", "Type hello"),
            ("Typed Hello World.", "Type Hello World."),
            ("Type Hello, how are you?", "Type Hello, how are you?"),
            ("Type the word hello and send it.", "Type the word hello and send it."),
            ("Do not type hello.", "Do not type hello."),
            ("Open Safari.", "Open Safari."),
            ("Search for Coral.", "Search for Coral"),
            ("Search for my.file.txt.", "Search for my.file.txt"),
        ]
        for (spoken, expected) in samples {
            #expect(AppModel.finalInstruction(spoken, prefix: "", phase: .idle) == expected)
        }
        // Manually entered text is kept verbatim.
        #expect(Command.parse("Type the word hello.") == .act(.type("the word hello.")))
        #expect(Command.parse("Type hello?") == .act(.type("hello?")))
        #expect(Command.parse("Type: hello then goodbye") == .act(.type("hello then goodbye")))
    }
}
