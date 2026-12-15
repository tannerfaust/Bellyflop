import Flight
import Testing

@testable import Bellyflop

@MainActor @Suite(.timeLimit(.minutes(1))) struct RecipientTests {
    private final class Recorder: Reasoner {
        var requests: [Request] = []

        func predict(_ request: Request) async throws -> Reply {
            requests.append(request)
            return Reply(request.review ? #"{"verdict":"allow"}"# : #"{"action":"answer","text":"OK"}"#)
        }
    }

    @Test func aLocalReviewCannotAuthorizeTheRemotePlanner() async throws {
        var config = Preferences()
        config.planner = Route(.openAI)
        config.useClassifier = true
        let model = Recorder()
        let runner = Runner(computer: Practice(), model: model)
        defer { runner.stop() }
        let events = AsyncStream.makeStream(of: Approval.self)
        runner.onPhase = { if case .approval(let check) = $0 { events.continuation.yield(check) } }
        var approvals = events.stream.makeAsyncIterator()
        runner.submit("Type Test", settings: config.settings)
        let action = try #require(await approvals.next())
        try #require(action.kind == .action)
        #expect(model.requests.map(\.review) == [true])
        runner.submit("What is highlighted?", settings: config.settings)
        let share = try #require(await approvals.next())
        #expect(share.kind == .sharing && share.title.contains(config.planner.host))
        #expect(model.requests.count == 1)
    }

    @Test(arguments: [Connection.openAI, .anthropic])
    func checkingAnActionDoesNotGrantScreenAccessEvenOnTheSameHost(_ provider: Connection) async throws {
        var config = Preferences()
        config.sight = .vision
        config.planner = Route(.openAI)
        config.classifier = Route(provider)
        config.useClassifier = true
        let model = Recorder()
        let runner = Runner(computer: Practice(), model: model)
        defer { runner.stop() }
        let events = AsyncStream.makeStream(of: Phase.self)
        runner.onPhase = { phase in
            if case .running = phase { return }
            events.continuation.yield(phase)
        }
        var states = events.stream.makeAsyncIterator()
        runner.submit("Type Test", settings: config.settings)
        guard case .approval(let review) = await states.next() else {
            Issue.record("Expected permission for the classifier")
            return
        }
        #expect(review.kind == .sharing && review.title.contains(config.classifier.host))
        #expect(model.requests.isEmpty)
        if provider != .openAI { #expect(!review.title.contains(config.planner.host)) }
        runner.approve(review)
        guard case .approval(let action) = await states.next() else {
            Issue.record("Expected separate permission for the edit")
            return
        }
        try #require(action.kind == .action)
        #expect(model.requests.map(\.review) == [true] && model.requests.first?.jpeg == nil)
        runner.submit("What is highlighted?", settings: config.settings)
        guard case .approval(let plan) = await states.next() else {
            Issue.record("Classifier permission was reused for a planner request")
            return
        }
        #expect(plan.kind == .sharing && plan.title.contains(config.planner.host))
        #expect(model.requests.count == 1)
        runner.stop()
        runner.approve(plan)
        #expect(model.requests.count == 1)
    }
}
