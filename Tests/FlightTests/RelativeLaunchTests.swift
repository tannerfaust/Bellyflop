import Testing

@testable import Flight

@MainActor
struct RelativeLaunchTests {
    @Test(arguments: ["next", "previous", "latest", "last", "current", "recent", "newest", "3"])
    func aReferenceAloneMustNotLaunchAnApplication(_ reference: String) async throws {
        let f = FlightFixture()
        f.settings.destination = "synthetic.invalid"
        defer { f.runner.stop() }

        _ = try await f.next("Open " + reference)

        #expect(f.mac.actions.isEmpty)
        #expect(f.model.requests.isEmpty)
    }

    @Test(arguments: ["next", "draw.io", "2048"])
    func aQuotedNameCanStillLaunchExactly(_ title: String) async throws {
        let f = FlightFixture()

        _ = try await f.next("Open “\(title)”")

        #expect(f.mac.actions == [.open(title)])
        #expect(f.model.requests.isEmpty)
    }
}
