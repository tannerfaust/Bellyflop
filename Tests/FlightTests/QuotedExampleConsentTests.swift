import Testing

@testable import Flight

@MainActor struct QuotedExampleConsentTests {
    @Test(arguments: ["‹Launch Notes›", "＂Open Safari＂", "〝Open Safari〞", "‚Open Safari‘"])
    func wholeExampleStaysLocalAfterPriorGrant(_ goal: String) async throws {
        let done = #"{"action":"answer","text":"Done"}"#
        let f = FlightFixture([done, done])
        f.settings.mode = .assist
        f.settings.destination = "planner.invalid"
        let share = try await f.approval("Summarize the minutes")
        f.runner.approve(share)
        #expect(try await f.next() == .done("Done"))
        let before = f.mac.captures.count
        #expect(try await f.failure(goal).contains("quotation"))
        #expect(f.model.requests.count == 1 && f.mac.captures.count == before)
        #expect(f.mac.actions.isEmpty)
    }
}
