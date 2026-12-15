import Testing

@testable import Flight

@MainActor struct LaunchBoundaryTests {
    private let done = #"{"action":"answer","text":"Done"}"#
    private let notes = #"{"action":"open","text":"Notes"}"#

    @Test(arguments: [
        "Do not open Notes", "Launch Notes or Calculator?", "Open Notes, no, switch to Calendar",
        "Leave Notes closed.", "What does this column mean?", "Take me to Calendar",
        "Bring Calculator forward", "Здесь ничего не меняй",
    ])
    func unresolvedLaunchCannotBecomeAutomaticAfterClassification(_ goal: String) async throws {
        let f = FlightFixture([notes, #"{"verdict":"allow"}"#, done])
        defer { f.runner.stop() }
        f.settings.mode = .assist
        f.settings.classifier = true
        let review = try await f.approval(goal)
        #expect(review.kind == .action && review.detail == "Open Notes")
        #expect(f.model.requests.map(\.review) == [false, true])
        #expect(f.mac.actions.isEmpty && f.yielded == 0)
    }

    @Test(arguments: ["「Open Safari」", "『Open Notes』", "„Open Mail“"])
    func localizedExampleIsNeverAPlannerRequest(_ goal: String) async throws {
        let f = FlightFixture([notes, done])
        f.settings.mode = .assist
        defer { f.runner.stop() }
        #expect(try await f.failure(goal).contains("quotation marks"))
        #expect(f.mac.captures.isEmpty && f.model.requests.isEmpty && f.mac.actions.isEmpty)
    }

    @Test(arguments: [
        "Open Safari then open Calendar", "Open “Safari” then launch Notes",
        "Launch “Nótes” then open Safari",
    ])
    func wrongAppCannotRunBeforeTheNamedStep(_ goal: String) async throws {
        let f = FlightFixture([notes, done])
        f.settings.mode = .assist
        #expect(try await f.failure(goal).contains("order"))
        #expect(f.model.requests.count == 1 && f.mac.actions.isEmpty)
    }

    @Test func matchingQuotedLaunchStepsKeepAssistAndDeclaredOrder() async throws {
        let f = FlightFixture([notes, #"{"action":"open","text":"Safari"}"#, done])
        f.settings.mode = .assist
        #expect(try await f.next("Open “Notes” then launch “Safari”") == .done("Done"))
        #expect(f.mac.actions == [.open("Notes"), .open("Safari")])
        #expect(f.model.requests.first?.prompt.contains("Safari") == false)
    }
}
