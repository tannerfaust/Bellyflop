import Flight
import Testing

@testable import Bellyflop

@MainActor @Suite(.timeLimit(.minutes(1))) final class SpokenBudgetPromptTests {
    private final class Pad: Computer, Reasoner {
        var requests = [Request]()
        var actions = [Action]()
        func clear() {}
        func observe(image: Bool, ocr: Bool) async throws -> Observation {
            #expect(!image && !ocr)
            return Observation(app: "Test", pid: 7, displayID: 3)
        }
        func observeFindField(after scene: Observation) async throws -> Observation { scene }
        func perform(_ action: Action, on scene: Observation, pace: Pace) async throws {
            actions.append(action)
        }
        func predict(_ request: Request) async throws -> Reply {
            requests.append(request)
            return Reply(#"{"verdict":"review"}"#)
        }
    }

    @Test(arguments: [true, false])
    func budgetIdentifiesThePendingPayloadAndPreservesTheDraft(find: Bool) async throws {
        let app = AppModel(preview: true)
        let pad = Pad()
        app.preferences.useClassifier = true
        app.preferences.maxCalls = 2
        app.currentTarget = { VoiceTarget(pid: 7, displayID: 3) }
        app.runner = Runner(computer: pad, model: pad)
        defer { app.runner.stop() }
        let events = AsyncStream.makeStream(of: Phase.self)
        app.runner.onPhase = { [weak app] phase in
            app?.phase = phase
            if case .running = phase { return }
            events.continuation.yield(phase)
        }
        var decisions = events.stream.makeAsyncIterator()
        if !find {
            app.submit("Type initial")
            _ = await decisions.next()
            app.runner.stop()
            _ = await decisions.next()
        }
        app.onVoice(.speechBegan)
        app.onVoice(.final(find ? "Search for Velvet." : "Type Midnight!"))
        if find {
            guard case .approval(let key) = await decisions.next() else {
                throw FlightError.message("Missing shortcut review")
            }
            app.runner.approve(key)
        }
        guard case .approval(let budget) = await decisions.next() else {
            throw FlightError.message("Missing budget prompt")
        }
        try #require(budget.kind == .budget)
        let draft = "Type corrected."
        app.editDraft(draft)
        let detail = app.approvalDetail(budget)
        #expect(detail.contains(budget.detail) && detail.contains("Cancel"))
        #expect(detail.contains(find ? "Find “Velvet”" : "Type “Midnight!”"))
        #expect(!detail.contains("corrected") && pad.requests.count == 1)
        app.submitDraft()
        guard case .approval(let card) = await decisions.next() else {
            throw FlightError.message("Missing pending text review")
        }
        #expect(card.detail == Action.type(find ? "Velvet" : "Midnight!").summary)
        #expect(app.approvalDetail(budget) == budget.detail && app.approvalDetail(card) == card.detail)
        #expect(app.draft == draft && pad.requests.count == 2)
        #expect(pad.actions == (find ? [.key("cmd+f")] : []))
    }
}
