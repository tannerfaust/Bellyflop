import Flight
import Testing

@testable import Bellyflop

@MainActor @Suite(.timeLimit(.minutes(1))) struct SpokenTypeCorrectionTests {
    private final class Editor: Computer, Reasoner {
        var entries: [String] = []
        var plans = 0
        var checks = 0
        var field = 0
        var observed: Int?
        func clear() {}
        func endObservation() { observed = nil }
        func observe(image: Bool, ocr: Bool) async throws -> Observation {
            observed = field
            return Observation(app: "Page", pid: 52, displayID: 3)
        }
        func checkTypingTarget(on scene: Observation) throws {
            guard observed == field else { throw FlightError.message("Editor changed") }
        }
        func perform(_ action: Action, on scene: Observation, pace: Pace) async throws {
            try checkTypingTarget(on: scene)
            if case .type(let text) = action { entries.append(text) }
        }
        func predict(_ request: Request) async throws -> Reply {
            if request.review {
                checks += 1
                return Reply(#"{"verdict":"review"}"#)
            }
            plans += 1
            return Reply(#"{"action":"answer","text":"Not a correction"}"#)
        }
    }

    @Test(arguments: [
        "No, change that to MiXeD-3.5!", "Actually, Monday.", "Monday.", "What time is it?",
        "No, don't change that to Monday.", "Change that to open Notes", "No, stop!",
    ])
    func anInterruptionCannotSilentlySendReplacementText(_ input: String) async throws {
        let app = AppModel(preview: true)
        let editor = Editor()
        let events = AsyncStream.makeStream(of: Phase.self)
        var phases = events.stream.makeAsyncIterator()
        app.runner = Runner(computer: editor, model: editor)
        app.runner.onPhase = { phase in
            if case .running = phase { return }
            events.continuation.yield(phase)
        }
        defer { app.runner.stop() }
        app.currentTarget = { VoiceTarget(pid: 52, displayID: 3) }
        app.preferences.useClassifier = true
        app.onVoice(.final("Type old"))
        guard case .approval(let old) = await phases.next() else {
            Issue.record("Expected an initial approval")
            return
        }
        app.onVoice(.speechBegan)
        #expect(await phases.next() == .paused)
        app.onVoice(.partial("No, change that"))
        app.onVoice(.final(input))
        app.runner.approve(old)
        try #require(await phases.next() == .idle)
        #expect(editor.plans == 0 && editor.checks == 1 && editor.entries.isEmpty)
        #expect(app.draft.isEmpty && !app.voiceIssue.isEmpty)
        app.onVoice(.speechBegan)
        app.onVoice(.final("Type: the word Monday."))
        guard case .approval(let fresh) = await phases.next() else {
            Issue.record("Expected a new typing review")
            return
        }
        app.runner.approve(old)
        #expect(app.voiceIssue.isEmpty && fresh.id != old.id && editor.entries.isEmpty)
        try #require(fresh.detail == Action.type("the word Monday.").summary)
        app.runner.approve(fresh)
        app.runner.approve(fresh)
        guard case .done = await phases.next() else {
            Issue.record("The replacement did not finish")
            return
        }
        #expect(editor.entries == ["the word Monday."] && editor.checks == 2 && editor.plans == 0)
    }

    @Test func colonProtectsExplicitLiteralPayloads() {
        for text in ["Type: the word Stop.", "Please type: the word “STOP”!", "TYPE: the word Hello?"] {
            #expect(AppModel.finalInstruction(text, prefix: "", phase: .idle) == text)
        }
        #expect(AppModel.finalInstruction("Type the word Stop.", prefix: "", phase: .idle) == "Type Stop")
    }
}
