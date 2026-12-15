import Testing

@testable import Flight

struct ShortcutGrammarTests {
    @Test(arguments: [
        ("Press ⌘F", "cmd+f"), ("Could you press the Return key?", "return"),
        ("Press CMD + Shift + G", "cmd+shift+g"), ("Press Command-F", "cmd+f"),
        ("Press ⇧⌘L", "shift+cmd+l"), ("Press option left arrow", "option+left"),
        ("Hit the Escape key", "escape"), ("Press Page Down", "pagedown"),
        ("Press shift ⇥", "shift+tab"), ("Would you hit Esc?", "escape"),
        ("Press ⌥⌘↑", "option+cmd+up"), ("Press control option return", "control+option+return"),
        ("Please press the space bar.", "space"), ("Press cmd+f", "cmd+f"), ("Press Escape", "escape"),
        ("Press Command Shift G", "cmd+shift+g"), ("Press Command + N", "cmd+n"),
        ("Press 4", "4"), ("Press ⇧⌘4", "shift+cmd+4"), ("Press the right arrow key", "right"),
    ])
    func oneExplicitChord(_ phrase: String, _ expected: String) {
        #expect(Command.parse(phrase) == .act(.key(expected)))
        #expect(Command.parse("Type: " + phrase) == .act(.type(phrase)))
        #expect(Command.suggestion(for: phrase) == nil)
    }

    @Test(arguments: [
        "Press a-z", "Press cmd++f", "Press CMD + Q twice", "Press ⌘", "Do not press Return",
        "Never press return", "Can you not hit d?", "Press enter then type no", "Press the key",
        "Press ctrl+control+A", "Press option-alt-G", "Hit Next if visible", "Press cmd+F and G",
        "Press comma", "Press F13", "Press ctrl +", "Press Shift ↵ twice", "Press option+shift++Z",
        "Press the red button", "Hit return and submit", "Hit Home or End", "Press + A",
        "Press -A", "Press ⇧⌘⌘L", "Press down 2 times", "Press ⌘-F if ready",
        "Press the New key", "Press ⌘F, then type", "Press A\nB", "Press a key now",
    ])
    func refusesToGuess(_ phrase: String) {
        #expect(Command.parse(phrase) == .model)
    }

    @MainActor @Test func shortcutStillRequiresReviewAndOriginalTarget() async throws {
        let f = FlightFixture()
        let request = try await f.approval("Could you press ⌘F?")
        #expect(f.mac.actions.isEmpty && f.model.requests.isEmpty)
        f.runner.stop()
        f.runner.approve(request)
        #expect(f.mac.actions.isEmpty && f.model.requests.isEmpty)

        let changed = FlightFixture()
        changed.mac.beforeFrame = { [weak mac = changed.mac] in mac?.pid = 43 }
        #expect(try await changed.failure("Press ⌘F").contains("changed"))
        #expect(changed.mac.actions.isEmpty && changed.model.requests.isEmpty)
    }
}
