import Testing

@testable import Flight

@MainActor
struct ExactLaunchTests {
    @Test(arguments: [
        ("Open The Ledger", "The Ledger"),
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

    @Test func leadingPeriodsNeverTurnIntoLaunches() {
        #expect(Command.parse("Open ..Notes") == .model)
        #expect(Command.parse("Open .Mail") == .model)
        #expect(Command.parse("Open Notes...") == .model)
    }
}
