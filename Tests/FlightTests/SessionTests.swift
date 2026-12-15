import Foundation
import Testing

@testable import Flight

@MainActor
@Suite("Consent and limits", .timeLimit(.minutes(1)))
struct SessionTests {
    @Test func classifierCannotDowngradeLocalReview() async throws {
        let f = FlightFixture([#"{"verdict":"allow"}"#])
        f.settings.mode = .assist
        f.settings.classifier = true
        f.settings.rules = "Draft only"
        f.settings.sight = .vision
        let approval = try await f.approval("Type message")
        #expect(approval.detail.contains("message"))
        #expect(f.mac.actions.isEmpty)
        let request = try #require(f.model.requests.first)
        #expect(request.review && request.jpeg == nil && request.system.contains("Draft only"))
        f.runner.approve()
        #expect(try await f.next() == .done("Typed the requested text."))
        #expect(f.mac.actions == [.type("message")])
        #expect(!f.runner.history.contains { $0.contains("message") })
    }

    @Test func classifierCanEscalateOrBlock() async throws {
        let f = FlightFixture([#"{"verdict":"review"}"#, #"{"verdict":"block"}"#, "unknown"])
        f.settings.classifier = true
        let approval = try await f.approval("scroll down")
        #expect(approval.detail.contains("Scroll"))
        #expect(f.mac.actions.isEmpty)
        f.runner.approve()
        _ = try await f.next()
        #expect(try await f.failure("scroll up").contains("classifier"))
        #expect(try await f.failure("scroll up").contains("classifier"))
        #expect(f.model.requests.map(\.review) == [true, true, true])
        #expect(f.mac.actions == [.scroll(540, at: nil)])
    }

    @Test func unavailableClassifierNeverFallsBackToLocalAllow() async throws {
        let f = FlightFixture()
        f.settings.classifier = true
        f.settings.mode = .assist
        #expect(try await f.failure("Scroll up") == "Unexpected model request")
        #expect(f.model.requests.map(\.review) == [true])
        #expect(f.mac.actions.isEmpty && f.reported.isEmpty)
    }

    @Test func secureTypingNeverEntersHistoryOrClassifier() async throws {
        let f = FlightFixture([#"{"verdict":"allow"}"#])
        f.settings.sight = .off
        f.settings.classifier = true
        f.mac.secure = true
        defer { f.runner.stop() }
        let state = try await f.next("Type synthetic-private-item")
        #expect(f.model.requests.isEmpty && f.runner.calls == 0)
        #expect(f.mac.actions.isEmpty)
        #expect(!f.runner.history.contains { $0.contains("synthetic-private-item") })
        guard case .failed = state else {
            Issue.record("Expected a secure-field rejection")
            return
        }
    }

    @Test func singleRequestBudgetAllowsOneCallBeforeStopping() async throws {
        let f = FlightFixture([#"{"action":"answer","text":"First"}"#])
        f.settings.maxCalls = 1
        defer { f.runner.stop() }
        try #require(try await f.next("First question") == .done("First"))
        #expect(try await f.failure("Next question").contains("limit"))
        #expect(f.model.requests.count == 1 && f.runner.calls == 1)
    }

    @Test func classifierSharesSessionRequestBudget() async throws {
        let f = FlightFixture([#"{"action":"scroll","amount":20}"#, #"{"verdict":"allow"}"#])
        f.settings.maxCalls = 2
        f.settings.classifier = true
        f.settings.mode = .assist
        let halfway = try await f.approval("Find the footer")
        #expect(halfway.title.contains("Halfway") && f.mac.actions.isEmpty)
        f.runner.approve()
        #expect(try await f.failure().contains("limit"))
        #expect(f.model.requests.map(\.review) == [false, true])
        #expect(f.mac.actions == [.scroll(20, at: nil)])
    }

    @Test func reviewedModelActionStillNeedsLocalConsent() async throws {
        let f = FlightFixture([
            #"{"action":"click","x":90,"y":240}"#, #"{"verdict":"allow"}"#,
            #"{"action":"answer","text":"Selected"}"#,
        ])
        f.settings.sight = .vision
        f.settings.classifier = true
        f.mac.labels = "[90,240] Menu"
        let review = try await f.approval("Choose the menu")
        #expect(review.point == Point(90, 240) && review.detail.contains("Menu"))
        #expect(f.mac.actions.isEmpty)
        #expect(f.model.requests.map(\.review) == [false, true])
        #expect(f.model.requests.first?.jpeg != nil && f.model.requests.last?.jpeg == nil)
        f.runner.approve()
        #expect(try await f.next() == .done("Selected"))
        #expect(f.mac.actions == [.click(Point(90, 240), count: 1, right: false)])
        #expect(f.runner.calls == 3)
    }

    @Test func remoteConsentIsScopedAndResettable() async throws {
        let f = FlightFixture(Array(repeating: #"{"action":"answer","text":"OK"}"#, count: 3))
        f.settings.destination = "first.invalid"
        let first = try await f.approval("What is this?")
        #expect(first.title.contains("first.invalid") && f.model.requests.isEmpty)
        f.runner.approve()
        #expect(try await f.next() == .done("OK"))
        #expect(try await f.next("Go on") == .done("OK"))
        f.settings.destination = "second.invalid"
        #expect(try await f.approval("Continue").title.contains("second.invalid"))
        #expect(f.model.requests.count == 2)
        f.runner.approve()
        #expect(try await f.next() == .done("OK"))
        f.runner.reset()
        #expect(try await f.next() == .idle)
        #expect(try await f.approval("Start over").title.contains("second.invalid"))
        f.runner.stop()
        f.runner.approve()
        #expect(try await f.next() == .idle)
        #expect(f.model.requests.count == 3)
    }

    @Test func budgetPausesBeforeSpendingAndResets() async throws {
        let f = FlightFixture()
        f.settings.maxCalls = 2
        let answer = #"{"action":"answer","text":"OK"}"#
        f.model.replies = [Reply(answer, tokens: -10), Reply(answer, tokens: Int.max)]
        #expect(try await f.next("First?") == .done("OK"))
        #expect(f.runner.tokens == 0)
        let halfway = try await f.approval("Second?")
        #expect(halfway.title.contains("Halfway") && f.runner.calls == 1)
        #expect(f.model.requests.count == 1)
        f.runner.approve()
        #expect(try await f.next() == .done("OK"))
        #expect(f.runner.calls == 2 && f.runner.tokens == 10_000_000)
        #expect(try await f.failure("Third?").contains("limit"))
        #expect(f.model.requests.count == 2)
        #expect(try await f.next("scroll up") == .done("Scroll up 540 px"))
        f.runner.reset()
        #expect(f.runner.calls == 0 && f.runner.tokens == 0)
        #expect(f.runner.history.isEmpty && f.runner.lastGoal.isEmpty && f.mac.clearCount == 1)
    }

    @Test func historyRemainsBounded() async throws {
        let f = FlightFixture()
        let longText = String(repeating: "é", count: 3200)
        f.model.replies = [Reply(#"{"action":"answer","text":"\#(longText)"}"#)]
        #expect(try await f.next(longText) == .done(longText))
        #expect(f.runner.history.map(\.count) == [2000, 2000])
        for i in 0..<20 {
            _ = try await f.next("Note label-\(i)")
        }
        #expect(f.runner.history.count == 32)
        #expect(!f.runner.history.contains { $0.contains("label-0") })
        #expect(f.runner.history.last?.contains("label-19") == true)
        let existing = f.runner.history
        #expect(try await f.failure(String(repeating: "é", count: 4001)).contains("8,000"))
        #expect(f.runner.history == existing)
        f.runner.submit("  ", settings: f.settings)
        #expect(f.runner.lastGoal == "Note label-19")
    }

    @Test(arguments: [false, true])
    func aPlanCannotAuthorizeTheReviewerOnItsOwnHost(localPlanner: Bool) async throws {
        let f = FlightFixture([#"{"action":"type","text":"sample"}"#, #"{"verdict":"allow"}"#])
        defer { f.runner.stop() }
        let host = "both.example.invalid"
        f.settings.classifier = true
        f.settings.classifierSharing = .remote(host)
        f.settings.destination = localPlanner ? nil : host
        f.settings.sight = .vision
        f.runner.submit("Write a greeting", settings: f.settings)
        if !localPlanner {
            let plan = try await f.approval()
            try #require(plan.kind == .sharing && f.model.requests.isEmpty && f.mac.captures.isEmpty)
            f.runner.approve(plan)
            f.runner.approve(plan)
        }
        let check = try await f.approval()
        try #require(check.kind == .sharing && check.title.contains(host))
        #expect(f.model.requests.map(\.review) == [false])
        f.runner.approve(check)
        f.runner.approve(check)
        let edit = try await f.approval()
        #expect(edit.kind == .action && f.mac.actions.isEmpty)
        #expect(f.model.requests.map(\.review) == [false, true])
        #expect(f.model.requests.first?.jpeg != nil && f.model.requests.last?.jpeg == nil)
    }
}
