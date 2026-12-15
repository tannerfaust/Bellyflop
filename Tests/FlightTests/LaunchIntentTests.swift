import Testing

@testable import Flight

@MainActor
struct LaunchIntentTests {
    @Test(arguments: [
        "Open no apps", "Open selected files", "Open no applications", "Open the highlighted tabs",
        "Launch nothing", "Open these folders", "Open both windows", "Open all my documents",
        "Launch anything but Mail", "Open Notes instead of Safari", "Open Mail but do not switch to it",
        "Open the current selection", "Open the last two attachments", "Open the next tab",
        "Open absolutely nothing", "Open zero apps", "Open marked folders", "Open my starred slides",
        "Open recent recordings", "Open two spreadsheets", "Open everything", "Open neither",
        "Launch 3 selections", "Open newly downloaded movies", "Open selected Photos",
        "Open no Notes", "Open 0 apps", "Open \"Mail\" and \"Notes\"", "Open “Mail” later",
        "Launch \"../Notes\"", "Open \"\"", "Open “Browser.app”", "Open \" Mail \"",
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

    @Test(arguments: [
        ("Open “No Agenda”", "No Agenda"), ("Launch \"All Trails\"", "All Trails"),
        ("Open \"Both Sides\", please.", "Both Sides"), ("Open “Every Day”", "Every Day"),
        ("Open “up  next”", "up  next"), ("Open “the Safari browser”", "the Safari browser"),
        ("Open “research and development”", "research and development"),
        ("Open google chrome", "google chrome"), ("Launch quicktime player", "quicktime player"),
        ("Open system settings", "system settings"), ("Open visual studio code", "visual studio code"),
        ("Open Paper Studio", "Paper Studio"), ("Open Ledger 2", "Ledger 2"),
    ])
    func exactTitlesReachOnlyTheirNamedTarget(_ input: String, _ name: String) async throws {
        let f = FlightFixture()
        defer { f.runner.stop() }
        _ = try await f.next(input)
        #expect(f.mac.actions == [.open(name)])
        #expect(f.model.requests.isEmpty)
    }
}
