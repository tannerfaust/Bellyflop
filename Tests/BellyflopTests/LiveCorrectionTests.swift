import Flight
import Foundation
import Testing

@testable import Bellyflop

@MainActor @Suite(.timeLimit(.minutes(1))) final class LiveCorrectionTests {
    private let first = Data([1])
    private let second = Data([2])
    private let third = Data([3])

    private struct Prediction: Sendable {
        let id: Int
        let window: LiveWindow
        let history: [String]
    }

    // Hold each prediction even after cancellation. Only the test controls completion order.
    private let started = AsyncStream.makeStream(of: Prediction.self)
    private let returned = AsyncStream.makeStream(of: Bool.self)
    private var gates = [Int: CheckedContinuation<LiveResult, any Error>]()
    private var count = 0
    private var results = [(window: LiveWindow, result: LiveResult)]()
    private var interruptions = 0
    private var working = false
    private lazy var stream: LocalStream = {
        let stream = LocalStream { [weak self] window, history in
            guard let self else { throw CancellationError() }
            count += 1
            defer { returned.continuation.yield(Task.isCancelled) }
            return try await withCheckedThrowingContinuation { gate in
                gates[count] = gate
                started.continuation.yield(Prediction(id: count, window: window, history: history))
            }
        }
        stream.onResult = { [weak self] in self?.results.append(($0, $1)) }
        stream.onError = { Issue.record("Unexpected error: \($0)") }
        stream.onSpeech = { [weak self] in self?.interruptions += 1 }
        stream.onWorking = { [weak self] in self?.working = $0 }
        return stream
    }()

    private func receive<T: Sendable>(_ stream: AsyncStream<T>) async throws -> T {
        var iterator = stream.makeAsyncIterator()
        return try #require(await iterator.next())
    }

    private func next() async throws -> Prediction { try await receive(started.stream) }

    @discardableResult
    private func finish(_ call: Prediction, heard: String, answer: String) async throws -> Bool {
        try await release(call, with: .success(LiveResult(heard: heard, action: .answer(answer))))
    }

    private func release(_ call: Prediction, with result: Result<LiveResult, any Error>) async throws -> Bool {
        let pending = gates.removeValue(forKey: call.id)
        let gate = try #require(pending)
        gate.resume(with: result)
        return try await receive(returned.stream)
    }

    private func cleanUp() {
        stream.stop()
        for gate in gates.values { gate.resume(throwing: CancellationError()) }
        gates.removeAll()
    }

    private func packets(_ count: Int, byte: UInt8 = 7) {
        let data = Data(repeating: byte, count: LiveWindows.packetSize)
        for _ in 0..<count { stream.append(data, level: byte == 0 ? 0 : 1) }
    }

    private func checkNextHistory(_ expected: [String]) async throws {
        stream.type("What next?")
        let followUp = try await next()
        #expect(followUp.window.stage == .typed && followUp.window.text == "What next?")
        #expect(followUp.history == expected)
        try await finish(followUp, heard: followUp.window.text, answer: "Review the summary.")
    }

    private func startComparison(at start: ContinuousClock.Instant) async throws -> Prediction {
        stream.frame(first)
        stream.noticeChanges(at: start)
        stream.frame(second)
        stream.noticeChanges(at: start + .seconds(4))
        return try await next()
    }

    @Test func aNewFrameRetiresASilentComparisonBeforeItReturns() async throws {
        defer { cleanUp() }
        let start = ContinuousClock.now
        let stale = try await startComparison(at: start)
        stream.frame(second)
        #expect(working)
        stream.frame(third)
        stream.noticeChanges(at: start + .seconds(8))
        #expect(working && count == 1)
        let cancelled = try await finish(stale, heard: "", answer: "Obsolete")
        #expect(cancelled && !working && results.isEmpty && interruptions == 0)
        stream.noticeChanges(at: start + .seconds(9))
        let fresh = try await next()
        #expect(fresh.window.stage == .change && fresh.window.earlier == first && fresh.window.jpeg == third)
        try await finish(fresh, heard: "", answer: "Current")
        #expect(results.map(\.window.jpeg) == [third] && !working)
        try await checkNextHistory([])
    }

    @Test(arguments: [false, true])
    func typedCorrectionBypassesActiveOrCancelledGuideWork(changeFirst: Bool) async throws {
        defer { cleanUp() }
        let start = ContinuousClock.now
        let stale = try await startComparison(at: start)
        if changeFirst { stream.frame(third) }
        stream.type("Where is Save?")
        let typed = try await next()
        stream.frame(first)
        let cancelled = try await release(stale, with: .failure(CancellationError()))
        #expect(cancelled && working && interruptions == 1)
        let dropped = try await finish(typed, heard: typed.window.text, answer: "Top right")
        #expect(!dropped && results.map(\.window.stage) == [.typed])
    }

    @Test func newerPreviewReplacesAnAnswerAboutAnOldFrame() async throws {
        defer { cleanUp() }
        stream.frame(first)
        packets(18)
        let old = try await next()
        #expect(old.window.stage == .preview && old.window.jpeg == first)
        stream.frame(second)
        packets(25)
        try await finish(old, heard: "Which tab?", answer: "Accounts")
        let current = try await next()
        #expect(current.window.stage == .preview && current.window.turn == old.window.turn)
        #expect(current.window.earlier == first && current.window.jpeg == second)
        #expect(results.compactMap(\.result.action).isEmpty)
        #expect(current.history.isEmpty)
        try await finish(current, heard: "Which tab is selected?", answer: "Billing")
        #expect(results.last?.window.jpeg == second && results.last?.result.action == .answer("Billing"))
    }

    @Test func supersededPreviewCanStillStopTheSameTurn() async throws {
        defer { cleanUp() }
        stream.frame(first)
        packets(18)
        let old = try await next()
        stream.frame(second)
        packets(25)
        try await finish(old, heard: "Stop listening.", answer: "")
        #expect(results.contains { LiveSession.stopPhrase($0.result.heard) })
    }

    @Test func pauseReplacesQueuedPreviewWithFinalOnTheLastSpokenFrame() async throws {
        defer { cleanUp() }
        stream.frame(first)
        packets(18)
        let preview = try await next()
        stream.frame(second)
        packets(25)
        stream.frame(third)
        packets(10, byte: 0)
        try await finish(preview, heard: "Read", answer: "12")

        let final = try await next()
        #expect(interruptions == 1 && working)
        #expect(results.isEmpty && final.history.isEmpty)
        #expect(final.window.stage == .final && final.window.turn == preview.window.turn)
        #expect(final.window.earlier == first && final.window.jpeg == third)
        #expect(final.window.pcm.count == 53 * LiveWindows.packetSize)
        try await finish(final, heard: "Read the total", answer: "83")
        #expect(results.map(\.window.stage) == [.final])
        #expect(results.first?.result.action == .answer("83"))
        try await checkNextHistory(["User: Read the total", "Assistant: 83"])
    }

    @Test(arguments: [false, true])
    func typedCorrectionCancelsAnInFlightFinalButKeepsPriorHistory(lateError: Bool) async throws {
        defer { cleanUp() }
        stream.frame(first)
        stream.type("Which section?")
        let seed = try await next()
        try await finish(seed, heard: seed.window.text, answer: "Billing")
        let prior = ["User: Which section?", "Assistant: Billing"]

        packets(4)
        stream.frame(second)
        packets(10, byte: 0)
        let stale = try await next()
        #expect(stale.window.stage == .final && stale.history == prior)
        stream.frame(third)
        stream.type("Read the due date instead")
        let correction = try await next()
        #expect(correction.window.turn > stale.window.turn && correction.history == prior)
        #expect(correction.window.stage == .typed && correction.window.jpeg == third)
        #expect(correction.window.earlier == nil && correction.window.pcm.isEmpty)
        let cancelled =
            if lateError {
                try await release(stale, with: .failure(FlightError.message("Stale prediction failed")))
            } else {
                try await finish(stale, heard: "Read the balance", answer: "45")
            }
        #expect(cancelled && working)
        try await finish(correction, heard: correction.window.text, answer: "Friday")
        #expect(results.map(\.window.turn) == [seed.window.turn, correction.window.turn])
        try await checkNextHistory(prior + ["User: Read the due date instead", "Assistant: Friday"])
    }

    @Test func typingDropsQueuedSpeechAndNewSpeechSupersedesTyping() async throws {
        defer { cleanUp() }
        stream.frame(first)
        packets(18)
        let old = try await next()
        stream.frame(second)
        packets(2)
        packets(10, byte: 0)
        stream.type("Check the address")
        let typed = try await next()
        #expect(typed.window.stage == .typed && typed.window.jpeg == second)
        let cancelledPreview = try await finish(old, heard: "Read the total", answer: "12")
        #expect(cancelledPreview && working)

        packets(4, byte: 9)
        stream.frame(third)
        packets(10, byte: 0)
        let spoken = try await next()
        #expect(spoken.window.stage == .final && spoken.window.turn > typed.window.turn)
        #expect(spoken.window.earlier == second && spoken.window.jpeg == third)
        let voice = Data(repeating: 9, count: 4 * LiveWindows.packetSize)
        #expect(spoken.window.pcm == voice + Data(count: 10 * LiveWindows.packetSize))
        #expect(spoken.history.isEmpty)
        try await finish(spoken, heard: "Just the city", answer: "Exeter")
        let cancelledType = try await finish(typed, heard: typed.window.text, answer: "High Street")
        #expect(cancelledType && !working)
        #expect(results.map(\.window.turn) == [spoken.window.turn])
        try await checkNextHistory(["User: Just the city", "Assistant: Exeter"])
    }

    @Test func muteClearsThePartialAndRejectsItsLateReplacement() async throws {
        defer { cleanUp() }
        let session = LiveSession.sample(localStream: stream)
        stream.frame(first)
        packets(18)
        let shown = try await next()
        try await finish(shown, heard: "Read", answer: "12")
        #expect(session.heard == "Read" && session.reply == "12")
        stream.frame(second)
        packets(25)
        let late = try await next()
        #expect(late.window.stage == .preview && session.working)
        session.toggleMicrophone()
        #expect(session.muted && !session.working && session.heard.isEmpty && session.reply.isEmpty)
        let cancelled = try await finish(late, heard: "Read the total", answer: "83")
        #expect(cancelled && !session.working && session.heard.isEmpty && session.reply.isEmpty)
        session.submit("Which tab?")
        let typed = try await next()
        #expect(typed.history.isEmpty)
        try await finish(typed, heard: typed.window.text, answer: "Billing")
        #expect(session.reply == "Billing" && !session.working)
    }

    @Test func muteClearsThePreviewWhileTheFinalIsStillRunning() async throws {
        defer { cleanUp() }
        let session = LiveSession.sample(localStream: stream)
        stream.frame(first)
        packets(18)
        let shown = try await next()
        try await finish(shown, heard: "Read", answer: "12")
        packets(10, byte: 0)
        let final = try await next()
        session.toggleMicrophone()
        #expect(session.working && session.heard.isEmpty && session.reply.isEmpty)
        let cancelled = try await finish(final, heard: "Read the total", answer: "83")
        #expect(!cancelled && !session.working && session.heard == "Read the total" && session.reply == "83")
    }

    @Test(arguments: [false, true])
    func muteKeepsCompletedLocalReplies(typed: Bool) async throws {
        defer { cleanUp() }
        let session = LiveSession.sample(localStream: stream)
        stream.frame(first)
        if typed {
            session.submit("Which tab?")
        } else {
            packets(3)
            packets(10, byte: 0)
        }
        let current = try await next()
        try await finish(current, heard: "Which tab?", answer: "Billing")
        session.toggleMicrophone()
        #expect(
            session.muted && !session.working && session.heard == "Which tab?" && session.reply == "Billing")
    }

    @Test func stopClearsContextEvenWhenTurnNumbersAreReused() async throws {
        defer { cleanUp() }
        stream.frame(first)
        stream.type("Which invoice?")
        let seed = try await next()
        try await finish(seed, heard: seed.window.text, answer: "302")
        stream.type("Read its total")
        let old = try await next()
        stream.stop()
        stream.type("No new frame yet")
        #expect(!working)

        stream.frame(third)
        stream.type("Which order?")
        let fresh = try await next()
        #expect(fresh.history.isEmpty && fresh.window.jpeg == third)
        try await finish(fresh, heard: fresh.window.text, answer: "604")
        stream.type("Read its status")
        let status = try await next()
        #expect(status.window.turn == old.window.turn)
        let cancelled = try await finish(old, heard: old.window.text, answer: "49")
        #expect(cancelled && working)
        try await finish(status, heard: status.window.text, answer: "Shipped")
        #expect(results.map(\.result.heard) == ["Which invoice?", "Which order?", "Read its status"])
        try await checkNextHistory([
            "User: Which order?", "Assistant: 604", "User: Read its status", "Assistant: Shipped",
        ])
    }
}
