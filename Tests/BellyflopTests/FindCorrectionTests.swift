import Flight
import Testing

@testable import Bellyflop

@MainActor @Suite(.timeLimit(.minutes(1))) final class FindCorrectionTests {
    private final class Page: Computer, Reasoner {
        var target = VoiceTarget(pid: 52, displayID: 3)
        var field = 0
        var observed: Int?
        var actions = [Action]()
        var checks = 0
        func clear() {}
        func endObservation() { observed = nil }
        func pinKeyboardTarget() throws -> VoiceTarget? { target }
        func observe(image: Bool, ocr: Bool) async throws -> Observation {
            #expect(!image && !ocr)
            observed = field
            return Observation(app: "Page", pid: target.pid, displayID: target.displayID)
        }
        func observeFindField(after scene: Observation) async throws -> Observation {
            // A second shortcut in an existing Find box doesn't prove a new field.
            guard field == 1, observed != field else { throw FlightError.message("No new Find field") }
            return try await observe(image: false, ocr: false)
        }
        func checkTypingTarget(on scene: Observation) throws {
            guard field == observed, target.pid == scene.pid, target.displayID == scene.displayID else {
                throw FlightError.message("Focus moved")
            }
        }
        func perform(_ action: Action, on scene: Observation, pace: Pace) async throws {
            try checkTypingTarget(on: scene)
            if action == .key("cmd+f") { field = 1 }
            actions.append(action)
        }
        func predict(_ request: Request) async throws -> Reply {
            #expect(request.review && request.jpeg == nil)
            checks += 1
            return Reply(#"{"verdict":"review"}"#)
        }
    }

    private let app = AppModel(preview: true)
    private let page = Page()
    private let events = AsyncStream.makeStream(of: Phase.self)

    init() {
        app.installed = false
        app.currentTarget = { [page] in page.target }
        app.runner = Runner(computer: page, model: page)
        app.runner.onPhase = { [weak app, events] phase in
            app?.phase = phase
            if case .running = phase { return }
            events.continuation.yield(phase)
        }
    }

    private func next() async throws -> Phase {
        var iterator = events.stream.makeAsyncIterator()
        return try #require(await iterator.next())
    }

    private func pendingFind() async throws -> Approval {
        app.onVoice(.speechBegan)
        app.onVoice(.partial("Search this page"))
        app.onVoice(.final("Search this page for Velvet."))
        var phase = try await next()
        if app.findReview?.step == .shortcut, case .approval(let key) = phase {
            app.runner.approve(key)
            phase = try await next()
        }
        guard case .approval(let first) = phase else { throw FlightError.message("No text review") }
        try #require(first.detail == Action.type("Velvet").summary)
        return first
    }

    @Test(arguments: [Mode.review, .assist])
    func submittedCorrectionRechecksTheSameFieldWithoutRepeatingFind(_ mode: Mode) async throws {
        defer { app.runner.stop() }
        app.preferences.mode = mode
        // The managed planner is absent. The independent reviewer is configured.
        app.preferences.classifier = Route(.ollama)
        app.preferences.useClassifier = mode == .review
        var obsolete = try await pendingFind()
        for query in ["velvet", "velvet."] {
            app.editDraft("Find: " + query)
            app.submitDraft()
            app.runner.approve(obsolete)
            guard case .approval(let fresh) = try await next() else {
                throw FlightError.message("Expected a fresh text review")
            }
            try #require(app.findReview?.step == .text && fresh.id != obsolete.id)
            #expect(fresh.detail == Action.type(query).summary)
            #expect(page.actions == [.key("cmd+f")])
            obsolete = fresh
        }
        app.runner.approve(obsolete)
        app.runner.approve(obsolete)
        #expect(try await next() == .done("Entered the search text."))
        #expect(page.actions == [.key("cmd+f"), .type("velvet.")])
        #expect(page.checks == (mode == .review ? 4 : 0))
        #expect(!app.runner.history.contains { $0.lowercased().contains("velvet") })
    }

    @Test func reviewerBecomingUnavailableWithdrawsThePriorSearch() async throws {
        defer { app.runner.stop() }
        app.installed = true
        app.preferences.useClassifier = true
        let obsolete = try await pendingFind()
        let priorChecks = page.checks
        app.installed = false
        app.editDraft("Find: velvet.")
        app.submitDraft()
        app.runner.approve(obsolete)
        #expect(try await next() == .idle)
        #expect(app.draft == "Find: velvet." && app.draftHint?.recovery == .classifier)
        #expect(page.actions == [.key("cmd+f")] && page.checks == priorChecks)
    }

    @Test(arguments: [true, false])
    func fieldOrAppChangeRejectsRevisionBeforeAnotherShortcut(moveApp: Bool) async throws {
        defer { app.runner.stop() }
        app.preferences.mode = .assist
        let obsolete = try await pendingFind()
        if moveApp { page.target = VoiceTarget(pid: 53, displayID: 3) } else { page.field = 2 }
        app.editDraft("Find: velvet")
        app.submitDraft()
        app.runner.approve(obsolete)
        guard case .failed = try await next() else {
            Issue.record("Moved destination must not reach text review")
            return
        }
        #expect(page.actions == [.key("cmd+f")])
        #expect(!app.runner.canResume)
    }

    @Test func latestCorrectionWinsBeforeReviewAndStopReleasesTheField() async throws {
        defer { app.runner.stop() }
        app.preferences.mode = .assist
        let obsolete = try await pendingFind()
        for text in ["Find: vElvet", "Find: velvet!"] {
            app.editDraft(text)
            app.submitDraft()
        }
        app.runner.approve(obsolete)
        guard case .approval(let fresh) = try await next() else {
            throw FlightError.message("Lost the latest correction")
        }
        #expect(fresh.detail == Action.type("velvet!").summary)
        app.runner.stop()
        try #require(try await next() == .idle)
        app.runner.approve(fresh)
        #expect(page.actions == [.key("cmd+f")] && page.observed == nil)
        page.field = 0
        let retry = try await pendingFind()
        #expect(retry.id != fresh.id && page.actions == [.key("cmd+f"), .key("cmd+f")])
    }
}
