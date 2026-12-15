import Testing

@testable import Flight

@MainActor
struct ExactLaunchTests {
    @Test(arguments: [
        ("Open The Ledger", "The Ledger"),
        ("Open up Mail", "Mail"),
        ("Open Up Next", "Up Next"),
        ("Launch My Tools", "My Tools"),
        ("Open The New York Times", "The New York Times"),
        ("Could you launch the Index?", "the Index"),
        ("Please open The  Journal on my Mac.", "The  Journal"),
        ("Launch The Calculator", "The Calculator"),
        ("Open The Notes, please.", "The Notes"),
        ("Open The Archive on my computer", "The Archive"),
    ])
    func launchKeepsExactTitle(_ input: String, _ title: String) async throws {
        let fixture = FlightFixture()
        _ = try await fixture.next(input)
        #expect(fixture.mac.actions == [.open(title)])
        #expect(fixture.model.requests.isEmpty)
    }

    @Test(arguments: [
        "Open that one again", "Open a blank tab in my browser", "Open a new tab", "Launch it",
        "Open the previous one", "Open this", "Open the selected file", "Open a new window in Safari",
        "Open that app again", "Open Notes in 30 minutes", "Open Safari once I am done",
        "Open Maps after lunch", "Open the website", "Open my latest document", "Open my browser",
        "Launch the current application", "Open Safari or Finder", "Open Safari then Mail",
        "Open this file in TextEdit", "Open that", "Launch the last app", "Open Notes tomorrow",
        "Open The Ledger unless I object", "Open ...Notes", "Open /Applications/Finder",
        "Open a new document", "Launch one of them", "Open the link",
    ])
    func ambiguousReferencesAreNotDirectLaunches(_ phrase: String) {
        #expect(Command.parse(phrase) == .model)
        #expect(Command.suggestion(for: phrase) == nil)
    }

    @Test func leadingPeriodsNeverTurnIntoLaunches() {
        #expect(Command.parse("Open ..Notes") == .model)
        #expect(Command.parse("Open .Mail") == .model)
        #expect(Command.parse("Open Notes...") == .model)
    }
}
