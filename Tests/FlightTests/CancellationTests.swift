import Foundation
import Testing

@testable import Flight

@MainActor
@Suite("Interruption", .timeLimit(.minutes(1)))
struct CancellationTests {
    @Test func replacementRevokesOldApproval() async throws {
        let f = FlightFixture()
        _ = try await f.approval("Type first")
        f.runner.submit("Type second", settings: f.settings)
        f.runner.approve()  // The previous card has already been revoked.
        let replacement = try await f.approval()
        #expect(replacement.detail.contains("second") && f.mac.actions.isEmpty)
        f.runner.approve()
        #expect(try await f.next() == .done("Typed the requested text."))
        #expect(f.mac.actions == [.type("second")])
        #expect(!f.runner.history.contains { $0.contains("second") || $0.contains("first") })
    }

    @Test func verbalStopRejectsPendingStep() async throws {
        let f = FlightFixture()
        _ = try await f.approval("Press Return")
        #expect(try await f.next("STOP!") == .idle)
        f.runner.approve()
        #expect(try await f.next("help") == .done(Command.help))
        #expect(f.mac.actions.isEmpty)
    }

    @Test func lateModelResultCannotOverrideNewGoal() async throws {
        let f = FlightFixture()
        f.settings.mode = .assist
        let gate = AsyncStream.makeStream(of: CheckedContinuation<Reply, Never>.self)
        var calls = gate.stream.makeAsyncIterator()
        f.model.suspended = { await withCheckedContinuation { gate.continuation.yield($0) } }
        f.runner.submit("Find the note", settings: f.settings)
        let old = try #require(await calls.next())
        f.runner.submit("scroll down", settings: f.settings)
        old.resume(returning: Reply(#"{"action":"open","text":"Notes"}"#, tokens: 500))
        #expect(try await f.next() == .done("Scroll down 540 px"))
        #expect(f.runner.lastGoal == "scroll down" && f.runner.tokens == 0)
        #expect(f.mac.actions == [.scroll(540, at: nil)])
        #expect(!f.runner.history.contains { $0.contains("Open Notes") })
    }

    @Test func pauseDropsInFlightObservation() async throws {
        let f = FlightFixture()
        let gate = AsyncStream.makeStream(of: CheckedContinuation<Void, Never>.self)
        var observations = gate.stream.makeAsyncIterator()
        f.mac.beforeFrame = { await withCheckedContinuation { gate.continuation.yield($0) } }
        f.runner.submit("Open Notes", settings: f.settings)
        let old = try #require(await observations.next())
        f.runner.pause()
        old.resume()
        #expect(try await f.next() == .paused)
        #expect(!f.runner.phase.active)
        #expect(try await f.next("help") == .done(Command.help))
        #expect(f.mac.actions.isEmpty && f.model.requests.isEmpty)
    }

    @Test func resetDuringClassificationDiscardsStaleVerdict() async throws {
        let f = FlightFixture()
        f.settings.classifier = true
        let gate = AsyncStream.makeStream(of: CheckedContinuation<Reply, Never>.self)
        var checks = gate.stream.makeAsyncIterator()
        f.model.suspended = { await withCheckedContinuation { gate.continuation.yield($0) } }
        f.runner.submit("Scroll up", settings: f.settings)
        let pending = try #require(await checks.next())
        f.runner.reset()
        pending.resume(returning: Reply(#"{"verdict":"allow"}"#, tokens: 500))
        #expect(try await f.next() == .idle)
        #expect(try await f.next("help") == .done(Command.help))
        #expect(f.runner.calls == 0 && f.runner.tokens == 0)
        #expect(f.mac.actions.isEmpty && !f.runner.history.contains { $0.contains("Scroll up") })
    }

    @Test func synchronousStopAtEachPhasePreventsSideEffects() async throws {
        for (status, goal) in [
            ("Starting…", "Open Calculator"), ("Reading the screen…", "What is visible?"),
            ("Thinking…", "What is visible?"), ("Scroll up 540 px", "scroll up"),
        ] {
            let f = FlightFixture()
            f.settings.sight = .vision
            let previous = f.runner.onPhase
            f.runner.onPhase = { [weak runner = f.runner] phase in
                previous(phase)
                if phase == .running(status) { runner?.stop() }
            }
            #expect(try await f.next(goal) == .idle)
            f.runner.onPhase = previous
            #expect(try await f.next("help") == .done(Command.help))
            #expect(f.mac.actions.isEmpty && f.model.requests.isEmpty)
            if status.contains("Reading") { #expect(f.mac.captures.isEmpty) }
        }
    }

    @Test func takeoverDuringFocusTransferStaysPaused() async throws {
        let f = FlightFixture()
        f.runner.yieldFocus = { [weak runner = f.runner] in runner?.pause() }
        #expect(try await f.next("Scroll down") == .paused)
        #expect(f.runner.phase == .paused && f.mac.actions.isEmpty)
    }

    @Test func cancelledRemoteConsentDoesNotAuthorizeLaterRequests() async throws {
        let f = FlightFixture([#"{"action":"answer","text":"OK"}"#])
        try #require(try await f.next("2 + 3") == .done("5"))
        let earlier = f.runner.history
        f.settings.destination = "example.invalid"
        let consent = try await f.approval("Describe this")
        f.runner.stop()
        #expect(try await f.next() == .idle)
        f.runner.approve()
        let fresh = try await f.approval("Another question")
        #expect(fresh.title == consent.title && fresh.id != consent.id)
        #expect(f.model.requests.isEmpty && f.runner.calls == 0)
        #expect(f.runner.history == earlier)
        f.runner.approve(fresh)
        try #require(try await f.next() == .done("OK"))
        let prompt = try #require(f.model.requests.first?.prompt)
        #expect(prompt.contains("2 + 3") && !prompt.contains("Describe this"))
        #expect(f.runner.history == earlier + ["You: Another question", "Bellyflop: OK"])
    }

    @Test func replacingAnUnsharedGoalKeepsFullHistoryIntact() async throws {
        let f = FlightFixture()
        for n in 1...16 { _ = try await f.next("2 + \(n)") }
        let earlier = f.runner.history
        try #require(earlier.count == 32)
        f.settings.destination = "example.invalid"
        let old = try await f.approval("Describe this")
        let replacement = try await f.approval("What is highlighted?")
        f.runner.approve(old)
        #expect(f.runner.phase == .approval(replacement))
        f.runner.pause(forSpeech: true)
        #expect(try await f.next() == .paused)
        #expect(f.runner.history == earlier && f.model.requests.isEmpty)
    }
}

@Test @MainActor func closedCardCannotApproveAnIdenticalReplacement() async throws {
    let f = FlightFixture()
    let old = try await f.approval("type hello")
    let fresh = try await f.approval("type hello")
    #expect(old.detail == fresh.detail && old.id != fresh.id)
    f.runner.approve(old)
    #expect(f.runner.phase == .approval(fresh))
    #expect(f.mac.actions.isEmpty)
    f.runner.approve(fresh)
    #expect(try await f.next() == .done("Typed the requested text."))
    #expect(f.mac.actions.count == 1)
}
