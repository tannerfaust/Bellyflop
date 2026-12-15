import Foundation
import Testing

@testable import Flight

@MainActor struct PlannerScopeTests {
    private let wait = #"{"action":"wait","amount":100}"#
    private let scroll = #"{"action":"scroll","amount":180}"#
    private let answer = #"{"action":"answer","text":"Finished"}"#

    @Test(arguments: [true, false])
    func waitCannotRetargetTheNextRequest(changeApp: Bool) async throws {
        let f = FlightFixture([wait, scroll, answer])
        f.settings.mode = .assist
        f.settings.sight = .vision
        f.settings.destination = "planner.invalid"
        let grant = try await f.approval("When this report loads, move down a little")
        try #require(grant.kind == .sharing && f.mac.captures.isEmpty)
        f.mac.beforeFrame = { [weak mac = f.mac] in
            guard let mac, mac.captures.count == 2 else { return }
            await Task.yield()
            if changeApp { mac.pid += 1 } else { mac.displayID += 1 }
            mac.imageData = Data([9])
        }
        f.runner.approve(grant)
        let result = try await f.next()
        #expect(f.model.requests.map(\.jpeg) == [Data([1, 2, 3])])
        #expect(f.mac.actions.isEmpty && f.runner.history.isEmpty)
        guard case .failed(let reason) = result else {
            Issue.record("Unexpected result on a changed target: \(result)")
            return
        }
        #expect(reason.contains("app or display changed"))
    }

    @Test func retryCannotUseAnotherAppAfterBudgetReview() async throws {
        let f = FlightFixture(["invalid", answer])
        f.settings.maxCalls = 2
        f.settings.sight = .text
        let grant = try await f.approval("Summarize this report")
        try #require(grant.kind == .budget)
        f.mac.pid += 1
        f.mac.labels = "[30,90] Another app"
        f.runner.approve(grant)
        let result = try await f.next()
        #expect(f.runner.calls == 1 && f.model.requests.count == 1)
        guard case .failed = result else {
            Issue.record("The correction followed another app")
            return
        }
    }

    @Test func scrollingDoesNotAuthorizeChangingApps() async throws {
        let f = FlightFixture([scroll, answer])
        f.settings.mode = .assist
        f.settings.sight = .text
        f.mac.beforeFrame = { [weak mac = f.mac] in
            guard let mac, mac.captures.count == 2 else { return }
            mac.pid += 1
        }
        let result = try await f.next("Move a little farther down the report")
        #expect(f.mac.actions == [.scroll(180, at: nil)])
        #expect(f.model.requests.count == 1)
        guard case .failed = result else {
            Issue.record("The verification request followed another app")
            return
        }
    }

    @Test func freshContentAndAnIntentionalLaunchRemainPossible() async throws {
        let f = FlightFixture([wait, #"{"action":"open","text":"Notes"}"#, answer])
        f.settings.mode = .assist
        f.settings.sight = .text
        f.mac.beforeFrame = { [weak mac = f.mac] in
            guard let mac else { return }
            if mac.captures.count == 2 { mac.labels = "[50,90] Export done" }
            if mac.captures.count == 3 { mac.pid += 1 }
        }
        #expect(try await f.next("When the export finishes, start Notes") == .done("Finished"))
        #expect(f.mac.actions == [.open("Notes")])
        try #require(f.model.requests.count == 3)
        #expect(f.model.requests[1].prompt.contains("Export done"))
    }
}
