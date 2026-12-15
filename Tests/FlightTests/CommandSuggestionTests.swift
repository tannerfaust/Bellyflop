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
