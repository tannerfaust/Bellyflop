import Testing

@testable import Flight

@MainActor
struct PlannerFindTests {
    private let search = "Use Command-F to look for Lantern in this window"
    private let replies = [
        #"{"action":"key","text":"cmd+f"}"#,
        #"{"action":"type","text":"Lantern"}"#,
        #"{"action":"answer","text":"Finished"}"#,
    ]

    @Test(arguments: [true, false])
    func fullAccessStillRequiresANewFindField(unchanged: Bool) async throws {
        let f = FlightFixture(replies)
        f.settings.mode = .fullAccess
        f.mac.findUnchanged = unchanged
        if unchanged {
            #expect(try await f.failure(search).contains("No new Find field"))
            #expect(f.mac.actions == [.key("cmd+f")])
        } else {
            #expect(try await f.next(search) == .done("Finished"))
            #expect(f.mac.actions == [.key("cmd+f"), .type("Lantern")])
        }
    }

    @Test func plannedFindDoesNotOfferTypingInAnUnchangedEditor() async throws {
        let f = FlightFixture(replies)
        f.mac.findUnchanged = true
        let shortcut = try await f.approval(search)
        try #require(shortcut.detail == Action.key("cmd+f").summary)
        f.runner.approve(shortcut)
        #expect(try await f.failure().contains("No new Find field"))
        #expect(f.mac.actions == [.key("cmd+f")])
        #expect(f.model.requests.count == 1)
    }

    @Test func assistStopsBeforeSharingOrTypingIntoAnotherField() async throws {
        for field in [
            Observation(app: "Other", pid: 15, displayID: 7),
            Observation(app: "Editor", pid: 42, displayID: 8),
            Observation(app: "Editor", pid: 42, displayID: 7, secure: true),
        ] {
            let f = FlightFixture(replies)
            f.settings.mode = .assist
            f.settings.sight = .vision
            f.settings.destination = "planner.invalid"
            f.mac.findField = field
            let grant = try await f.approval(search)
            try #require(grant.kind == .sharing)
            f.runner.approve(grant)
            #expect(try await f.failure().contains("search target changed"))
            #expect(f.model.requests.count == 1)
            #expect(f.mac.actions == [.key("cmd+f")])
        }
    }

    @Test func confirmedFindStillReviewsText() async throws {
        let f = FlightFixture(replies)
        f.settings.pace = .fast
        let shortcut = try await f.approval(search)
        f.runner.approve(shortcut)
        let text = try await f.approval()
        #expect(text.detail == Action.type("Lantern").summary)
        #expect(f.mac.actions == [.key("cmd+f")])
        f.runner.approve(text)
        #expect(try await f.next() == .done("Finished"))
        #expect(f.mac.actions == [.key("cmd+f"), .type("Lantern")])
    }
}
