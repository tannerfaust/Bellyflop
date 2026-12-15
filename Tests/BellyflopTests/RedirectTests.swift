import Flight
import Testing

@testable import Bellyflop

@MainActor
@Suite("Typed and spoken redirects", .timeLimit(.minutes(1)))
struct RedirectTests {
    private final class Model: Reasoner {
        func predict(_ request: Request) async throws -> Reply {
            Reply(#"{"action":"answer","text":"OK"}"#)
        }
    }

    // Drive the actual command handlers without installing a global monitor.
    private func makeApp() -> AppModel {
        let app = AppModel(preview: true)
        app.runner = Runner(computer: Practice(), model: Model())
        app.runner.onPhase = { [weak app] in app?.phase = $0 }
        app.currentTarget = { VoiceTarget(pid: 7, displayID: 9) }
        return app
    }

    @Test func typedStopAtTheBudgetPromptNeverContinues() async throws {
        let app = makeApp()
        defer { app.stop() }
        app.preferences.maxCalls = 2
        let decisions = AsyncStream.makeStream(of: Phase.self)
        app.runner.onPhase = { [weak app] phase in
            app?.phase = phase
            if case .running = phase { return }
            decisions.continuation.yield(phase)
        }
        var results = decisions.stream.makeAsyncIterator()
        app.submit("First question")
        try #require(await results.next() == .done("OK"))
        app.submit("Second question")
        let pause = await results.next()
        try #require(app.pendingBudget != nil && pause == app.phase)
        app.draft = "Please stop!"
        app.submitDraft()
        #expect(await results.next() == .idle)
        #expect(app.runner.calls == 1 && app.draft.isEmpty)
    }

    @Test func typedCorrectionSupersedesOnlyTheCurrentPhrase() async throws {
        let app = makeApp()
        defer { app.stop() }
        app.listening = true
        app.onVoice(.speechBegan)
        app.onVoice(.partial("Open Calculator"))
        app.draft = "Help"
        app.submitDraft()
        #expect(app.transcript.isEmpty)
        try await Task.sleep(for: .milliseconds(450))
        #expect(app.lastRequest == "Help")
        app.onVoice(.partial("Open Notes"))
        #expect(app.transcript.isEmpty)
        app.onVoice(.final("Open Notes"))
        #expect(app.lastRequest == "Help")
        app.onVoice(.speechBegan)
        app.onVoice(.final("1+2"))
        #expect(app.lastRequest == "1+2")
    }

    @Test func aFinalWithoutAnyPreviewCannotReplaceTypedWork() {
        let app = makeApp()
        defer { app.stop() }
        app.listening = true
        app.draft = "Help"
        app.submitDraft()
        app.onVoice(.final("Open Notes"))
        #expect(app.lastRequest == "Help")
        app.onVoice(.speechBegan)
        app.onVoice(.final("2+2"))
        #expect(app.lastRequest == "2+2")
    }

    @Test func aSpokenStopStillWinsAfterATypedCorrection() {
        let app = makeApp()
        app.onVoice(.speechBegan)
        app.draft = "Help"
        app.submit()
        app.onVoice(.final("Stop now"))
        #expect(app.runner.phase == .idle)
    }
}
