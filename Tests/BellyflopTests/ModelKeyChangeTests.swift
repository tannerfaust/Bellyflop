import Flight
import Testing

@testable import Bellyflop

@MainActor @Suite(.timeLimit(.minutes(1))) struct ModelKeyChangeTests {
    private final class Pad: Computer, Reasoner {
        var requests: [Request] = []

        func observe(image: Bool, ocr: Bool) async throws -> Observation {
            Observation(app: "Editor", pid: 17, displayID: 1)
        }
        func perform(_ action: Action, on scene: Observation, pace: Pace) async throws {
            Issue.record("Unexpected action")
        }
        func clear() {}
        func predict(_ request: Request) async throws -> Reply {
            requests.append(request)
            return Reply(#"{"action":"answer","text":"First account reply"}"#)
        }
    }

    private let app = AppModel(preview: true)
    private let pad = Pad()
    private let events = AsyncStream.makeStream(of: Phase.self)

    init() {
        app.runner = Runner(computer: pad, model: pad)
        app.runner.onPhase = { [events] phase in
            switch phase {
            case .approval, .done, .failed: events.continuation.yield(phase)
            default: break
            }
        }
        var route = Route(.compatible)
        route.url = "https://example.invalid/v1"
        route.model = "example"
        app.preferences.planner = route
        app.preferences.maxCalls = 2
    }

    private func next() async throws -> Phase {
        var iterator = events.stream.makeAsyncIterator()
        return try #require(await iterator.next())
    }

    private func approveFirstTurn() async throws {
        app.submit("Explain the first account report")
        guard case .approval(let share) = try await next() else {
            throw FlightError.message("Expected sharing approval.")
        }
        try #require(share.kind == .sharing)
        app.runner.approve(share)
        try #require(try await next() == .done("First account reply"))
    }

    @Test func changingKeyWithdrawsBudgetAndRequiresFreshSharingWithoutPriorHistory() async throws {
        try await approveFirstTurn()
        app.submit("Explain another report")
        guard case .approval(let budget) = try await next() else {
            throw FlightError.message("Expected budget approval.")
        }
        try #require(budget.kind == .budget)
        app.draft = "Unsent draft"
        app.modelList = ["Old account model"]
        app.modelsRoute = app.preferences.planner
        var saved = false
        let previousEditor = app.draftID
        app.changeModelKey { saved = true }
        #expect(saved)
        #expect(app.draftID != previousEditor)
        app.runner.approve(budget)
        #expect(app.runner.phase == .idle)
        #expect(app.runner.calls == 0 && app.runner.history.isEmpty)
        #expect(app.draft == "Unsent draft" && app.lastRequest.isEmpty)
        #expect(app.modelsRoute == nil && app.modelList.isEmpty)

        app.submit("Explain the new account report")
        guard case .approval(let fresh) = try await next() else {
            throw FlightError.message("Expected a new sharing approval.")
        }
        try #require(fresh.kind == .sharing && pad.requests.count == 1)
        app.runner.approve(fresh)
        #expect(try await next() == .done("First account reply"))
        let prompt = try #require(pad.requests.last?.prompt)
        #expect(prompt.contains("new account report"))
        #expect(!prompt.contains("first account report") && !prompt.contains("First account reply"))
    }

    @Test func rejectedChangeKeepsTheCurrentSession() async throws {
        try await approveFirstTurn()
        let history = app.runner.history
        let currentEditor = app.draftID
        do {
            try app.changeModelKey { throw FlightError.message("Rejected") }
            Issue.record("Expected the write to fail")
        } catch {
            #expect(app.draftID == currentEditor)
            #expect(app.runner.calls == 1 && app.runner.history == history)
        }
        app.submit("Explain another report")
        guard case .approval(let budget) = try await next() else {
            throw FlightError.message("Expected budget approval.")
        }
        #expect(budget.kind == .budget && pad.requests.count == 1)
        app.runner.stop()
    }
}
