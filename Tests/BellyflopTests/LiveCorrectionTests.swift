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
        let pending = gates.removeValue(forKey: call.id)
        let gate = try #require(pending)
        gate.resume(returning: LiveResult(heard: heard, action: .answer(answer)))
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

    @Test func newerPreviewReplacesAnAnswerAboutAnOldFrame() async throws {
        defer { cleanUp() }
        stream.frame(first)
        packets(18)
        let old = try await next()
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
}
