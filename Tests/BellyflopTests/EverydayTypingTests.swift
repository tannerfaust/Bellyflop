import Flight
import Testing

@testable import Bellyflop

@MainActor @Suite("Everyday typing", .timeLimit(.minutes(1))) final class EverydayTypingTests {
    private final class Editor: Computer, Reasoner {
        var target = VoiceTarget(pid: 41, displayID: 17)
        var field = 0
        var contents = ["", ""]
        var observations = 0
        var yields = 0
        private var observedField: Int?

        func observe(image: Bool, ocr: Bool) async throws -> Observation {
            #expect(!image && !ocr)
            observations += 1
            observedField = field
            return Observation(app: "Editor", pid: target.pid, displayID: target.displayID)
        }

        func endObservation() { observedField = nil }
        func clear() {}

        func perform(_ action: Action, on scene: Observation, pace: Pace) async throws {
            guard case .type(let text) = action else {
                throw FlightError.message("Unexpected input")
            }
            // Simulate the desktop refusing to type into a different focused element.
            guard observedField == field, scene.pid == target.pid, scene.displayID == target.displayID else {
                throw FlightError.message("Editor focus changed")
            }
            contents[field] += text
        }

        func predict(_ request: Request) async throws -> Reply {
            throw FlightError.message("Unexpected model request")
        }
    }

    private let app = AppModel(preview: true)
    private let editor = Editor()
    private let events = AsyncStream.makeStream(of: Phase.self)

    init() {
        app.currentTarget = { [editor] in editor.target }
        app.runner = Runner(computer: editor, model: editor)
        app.runner.yieldFocus = { [editor] in editor.yields += 1 }
        // Observe Runner directly. AppModel's UI phase observer installs a global event monitor.
        app.runner.onPhase = { [events] phase in
            if case .running = phase { return }
            events.continuation.yield(phase)
        }
    }

    private func next() async throws -> Phase {
        var iterator = events.stream.makeAsyncIterator()
        return try #require(await iterator.next())
    }

    private func review(_ text: String) async throws -> Approval {
        let phase = try await next()
        guard case .approval(let request) = phase else {
            throw FlightError.message("Expected typing review, got \(phase)")
        }
        #expect(request.kind == .action && request.displayID == editor.target.displayID)
        #expect(request.detail == Action.type(text).summary)
        #expect(app.runner.calls == 0)
        return request
    }

    private func approve(_ request: Approval) async throws {
        app.runner.approve(request)
        app.runner.approve(request)
        guard case .done = try await next() else { throw FlightError.message("Typing did not finish") }
        #expect(app.runner.calls == 0)
    }

    @Test(arguments: [
        ("Type Hello", "Hello"), ("Type: Hello", "Hello"),
        ("Type Hello,  Привет! Café №4?", "Hello,  Привет! Café №4?"),
        ("Type the word hello.", "the word hello."), ("Type stop.", "stop."),
    ])
    func returnAndRepeatedApprovalInsertExactlyOneLiteralLine(_ command: String, _ text: String) async throws {
        defer { app.runner.stop() }
        app.draft = command
        app.submitDraft()
        app.submitDraft()
        let request = try await review(text)
        #expect(app.draft.isEmpty && editor.contents == ["", ""] && editor.yields == 0)
        try await approve(request)
        #expect(editor.observations == 1 && editor.yields == 1)
        #expect(editor.contents == [text, ""])
        #expect(!app.runner.history.contains { $0.contains(text) })
    }

    @Test func typedCorrectionWithdrawsReviewAndIgnoresTheLateTranscript() async throws {
        defer { app.runner.stop() }
        app.draft = "Type draft"
        app.submitDraft()
        let old = try await review("draft")
        app.onVoice(.speechBegan)
        try #require(try await next() == .paused)
        app.onVoice(.partial("Type Monday"))
        app.draft = "Type Tuesday, 9 am."
        app.submitDraft()
        app.onVoice(.final("Type Monday."))
        let revised = try await review("Tuesday, 9 am.")
        app.runner.approve(old)
        #expect(app.runner.phase == .approval(revised) && editor.yields == 0)
        #expect(editor.contents == ["", ""])
        try await approve(revised)
        #expect(editor.contents == ["Tuesday, 9 am.", ""])

        editor.field = 1
        app.onVoice(.speechBegan)
        app.onVoice(.partial("Type Hello"))
        #expect(!app.runner.phase.active && editor.observations == 2)
        app.onVoice(.final("Type stop."))
        let spoken = try await review("stop.")
        #expect(editor.contents == ["Tuesday, 9 am.", ""])
        try await approve(spoken)
        #expect(editor.contents == ["Tuesday, 9 am.", "stop."] && editor.yields == 2)
    }

    @Test func stopWithdrawsThePendingEdit() async throws {
        defer { app.runner.stop() }
        app.draft = "Type hello"
        app.submitDraft()
        let pending = try await review("hello")
        app.draft = "Stop"
        app.submitDraft()
        app.runner.approve(pending)
        #expect(app.runner.phase == .idle && app.draft.isEmpty)
        #expect(editor.contents == ["", ""] && editor.yields == 0)
    }

    @Test(arguments: [VoiceTarget(pid: 42, displayID: 17), VoiceTarget(pid: 41, displayID: 18)])
    func targetSwitchBeforeFirstObservationCannotRedirectTyping(_ replacement: VoiceTarget) async throws {
        defer { app.runner.stop() }
        app.draft = "Type Hello"
        app.submitDraft()
        // Still on the same main actor turn. The Runner task has not observed the editor yet.
        #expect(editor.observations == 0)
        editor.target = replacement
        let result = try await next()
        guard case .failed = result else {
            Issue.record("A different app or display reached \(result)")
            return
        }
        #expect(editor.contents == ["", ""] && editor.yields == 0 && app.runner.calls == 0)
    }

    @Test func lostFocusRequiresAnExplicitRetryAndFreshReview() async throws {
        defer { app.runner.stop() }
        app.draft = "Type Hello!"
        app.submitDraft()
        let first = try await review("Hello!")
        editor.field = 1
        app.runner.approve(first)
        guard case .failed = try await next() else {
            Issue.record("Expected the focus change to stop the edit")
            return
        }
        #expect(editor.contents == ["", ""] && !app.runner.canResume)
        app.restoreDraft()
        try #require(try await next() == .idle)
        #expect(app.draft == "Type Hello!")
        app.submitDraft()
        let retry = try await review("Hello!")
        app.runner.approve(first)
        #expect(retry.id != first.id && app.runner.phase == .approval(retry))
        try await approve(retry)
        #expect(editor.contents == ["", "Hello!"] && editor.observations == 2)
    }
}
