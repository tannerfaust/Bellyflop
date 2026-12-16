import Flight
import Testing

@testable import Bellyflop

@MainActor @Suite(.timeLimit(.minutes(1))) struct ClassifierRecoveryTests {
    private final class Pad: Computer, Reasoner {
        var requests: [Bool] = []
        var failPlanner = false
        var reviewText: String?
        var missingField = false

        func clear() {}
        func observe(image: Bool, ocr: Bool) async throws -> Observation {
            Observation(app: "Editor", pid: 17, displayID: 1)
        }
        func checkTypingTarget(on scene: Observation) throws {
            if missingField { throw FlightError.message("The destination changed.") }
        }
        func perform(_ action: Action, on scene: Observation, pace: Pace) async throws {
            Issue.record("No action was approved.")
        }
        func predict(_ request: Request) async throws -> Reply {
            requests.append(request.review)
            if request.review, let reviewText { return Reply(reviewText) }
            if request.review || failPlanner { throw FlightError.message("Model unavailable.") }
            return Reply(#"{"action":"type","text":"sample"}"#)
        }
    }

    @Test(arguments: ["  Find: invoice  ", "  Explain this document  "])
    func providerRecoveryFollowsTheFailedRequest(_ text: String) async throws {
        let app = AppModel(preview: true)
        let pad = Pad()
        app.runner = Runner(computer: pad, model: pad)
        app.currentTarget = { VoiceTarget(pid: 17, displayID: 1) }
        app.preferences.planner = Route(.studio)
        app.preferences.planner.model = "planner"
        app.preferences.useClassifier = true
        app.preferences.classifier = Route(.studio)
        app.preferences.classifier.model = "reviewer"
        var opened: Page?
        app.openSettings = { opened = $0 }
        let events = AsyncStream.makeStream(of: Phase.self)
        app.runner.onPhase = { [weak app] phase in
            app?.phase = phase
            switch phase {
            case .approval, .done, .failed: events.continuation.yield(phase)
            default: break
            }
        }
        defer { app.runner.stop() }
        var phases = events.stream.makeAsyncIterator()
        app.editDraft(text)
        app.submitDraft()
        try #require(await phases.next() == .failed("Model unavailable."))
        #expect(app.failureRecovery == .classifier)
        app.recover(.classifier)
        #expect(opened == .models && app.showActionChecks)
        #expect(app.draft.utf8.elementsEqual(text.utf8))
        #expect(pad.requests == (Command.parse(text) == .model ? [false, true] : [true]))

        // The same description on a new planner request belongs to Planner.
        pad.failPlanner = true
        app.editDraft("Explain another document")
        app.submitDraft()
        try #require(await phases.next() == .failed("Model unavailable."))
        #expect(app.failureRecovery == .models)

        pad.failPlanner = false
        pad.reviewText = #"{"verdict":"allow","verdict":"block"}"#
        pad.requests.removeAll()
        app.editDraft(text)
        app.submitDraft()
        try #require(await phases.next() == .failed("The classifier returned an invalid verdict."))
        #expect(app.failureRecovery == .classifier)
        #expect(pad.requests.filter { $0 }.count == 1)

        // A completed review can block a step without a provider failure.
        pad.reviewText = #"{"verdict":"block"}"#
        app.editDraft(text)
        app.submitDraft()
        guard case .failed = await phases.next() else {
            Issue.record("Expected a blocked action.")
            return
        }
        #expect(app.failureRecovery == nil)

        pad.missingField = true
        pad.requests.removeAll()
        app.editDraft("Explain a third document")
        app.submitDraft()
        try #require(await phases.next() == .failed("The destination changed."))
        #expect(app.failureRecovery == nil)
        #expect(pad.requests == [false])
    }
}
