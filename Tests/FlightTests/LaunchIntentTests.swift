import Testing

@testable import Flight

@MainActor
struct LaunchIntentTests {
    @Test(arguments: [
        "Open no apps", "Open selected files", "Open no applications", "Open the highlighted tabs",
        "Launch nothing", "Open these folders", "Open both windows", "Open all my documents",
        "Launch anything but Mail", "Open Notes instead of Safari", "Open Mail but do not switch to it",
        "Open the current selection", "Open the last two attachments", "Open the next tab",
    ])
    func needsASingleNamedApplication(_ input: String) async throws {
        let f = FlightFixture()
        f.settings.destination = "synthetic.invalid"
        defer { f.runner.stop() }

        #expect(Command.parse(input) == .model)
        #expect(Command.suggestion(for: input) == nil)
        _ = try await f.next(input)

        #expect(f.mac.actions.isEmpty)
        #expect(f.model.requests.isEmpty)
    }
}
