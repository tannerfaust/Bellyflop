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
    private func makeApp(computer: Practice = Practice()) -> AppModel {
        let app = AppModel(preview: true)
        app.runner = Runner(computer: computer, model: Model())
        app.runner.onPhase = { [weak app] in app?.phase = $0 }
        app.currentTarget = { VoiceTarget(pid: 7, displayID: 9) }
        return app
    }

    @Test func redirectBetweenGuidanceAndApprovalChangesOnlyTheRevisedColor() async throws {
        let palette = Practice()
        let app = makeApp(computer: palette)
        defer { app.stop() }
        app.preferences.sight = .text
        app.preferences.mode = .review
        let decisions = AsyncStream.makeStream(of: Phase.self)
        app.runner.onPhase = { [weak app] phase in
            app?.phase = phase
            if case .running = phase { return }
            decisions.continuation.yield(phase)
        }
        var results = decisions.stream.makeAsyncIterator()
        var actions: [Action] = []
        app.runner.onAction = { if $0.controlsMac { actions.append($0) } }
        app.submit("Point to Coral")
        try #require(await results.next() == .done("Found “Coral”."))
        #expect(palette.pointer == Point(500, 435) && palette.selection == nil)
        app.draft = "Click Coral"
        app.submitDraft()
        guard case .approval(let old) = await results.next() else {
            Issue.record("Expected review of Coral")
            return
        }
        app.onVoice(.speechBegan)
        try #require(await results.next() == .paused)
        app.onVoice(.final("Click Sky"))
        guard case .approval(let revised) = await results.next() else {
            Issue.record("Expected review of Sky")
            return
        }
        app.runner.approve(old)
        #expect(app.phase == .approval(revised) && palette.selection == nil)
        app.runner.approve(revised)
        try #require(await results.next() == .done("Clicked “Sky”."))
        app.submit("Click Apply")
        guard case .approval(let apply) = await results.next() else {
            Issue.record("Expected review of Apply")
            return
        }
        app.runner.approve(apply)
        try #require(await results.next() == .done("Clicked “Apply”."))
        #expect(palette.applied?.name == "Sky" && app.runner.calls == 0)
        #expect(
            actions == [
                .click(Point(805, 435), count: 1, right: false),
                .click(Point(500, 805), count: 1, right: false),
            ])
    }

    @Test(arguments: ["Stop Live", "Stop listening!", "Please stop!", "Стоп"])
    func liveStopAtBudgetReviewEndsSharing(_ draft: String) {
        let app = makeApp()
        let session = LiveSession.sample()
        session.onEnd = { [weak app] _ in app?.live = nil }
        app.live = session
        defer { app.stop() }
        app.phase = .approval(Approval("Halfway", "Check", kind: .budget))
        app.draft = draft
        app.submitDraft()
        #expect(session.stopped && app.live == nil && app.phase == .idle && app.draft.isEmpty)
        #expect(app.runner.calls == 0)
    }

    @Test(arguments: ["Stop", "Stop Live", "Stop listening!", "Стоп"])
    func stopWhileConnectingCannotStartSharingLater(_ command: String) {
        let app = makeApp()
        let session = LiveSession(target: .init(pid: 7, displayID: 9), prefs: Preferences(), startMuted: true)
        session.onEnd = { [weak app] _ in app?.live = nil }
        app.live = session
        defer { app.stop() }
        app.draft = "Describe the button"
        #expect(!app.canSubmitDraft)
        app.submitDraft()
        #expect(!session.stopped && app.draft == "Describe the button")
        app.draft = command
        #expect(app.canSubmitDraft)
        app.submitDraft()
        #expect(session.stopped && app.live == nil && app.draft.isEmpty && app.runner.calls == 0)
    }

    @Test func stopAtLiveConsentWithdrawsThePrompt() {
        let app = makeApp()
        app.confirmingLive = true
        app.draft = "Stop"
        app.submitDraft()
        #expect(!app.confirmingLive && app.draft.isEmpty && app.live == nil)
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
