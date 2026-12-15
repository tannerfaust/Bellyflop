import Flight
import Foundation
import Testing

@testable import Bellyflop

@MainActor @Suite(.timeLimit(.minutes(1)))
struct LiveFreshnessTests {
    private let a = Data([1])
    private let b = Data([2])
    private let c = Data([3])
    private let packet = Data(count: LiveWindows.packetSize)

    private func waitFor(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(3)
        while !condition(), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(2)) }
        try #require(condition())
    }

    @Test func silentGuideDiscardsAComparisonThatFinishedOnANewerScreen() async throws {
        var resume: CheckedContinuation<Void, Never>?
        var shown = [Data]()
        var comparisons = [LiveWindow]()
        var working = false
        let stream = LocalStream { input, _ in
            comparisons.append(input)
            if comparisons.count == 1 { await withCheckedContinuation { resume = $0 } }
            return LiveResult(heard: "", action: .answer("The number changed"))
        }
        defer {
            stream.stop()
            resume?.resume()
        }
        stream.onResult = { input, _ in shown.append(input.jpeg) }
        stream.onWorking = { working = $0 }
        let now = ContinuousClock.now
        stream.frame(a)
        stream.noticeChanges(at: now)
        stream.frame(b)
        stream.noticeChanges(at: now + .seconds(4))
        try await waitFor { resume != nil }
        stream.frame(c)
        resume?.resume()
        resume = nil
        try await waitFor { !working }
        #expect(shown.isEmpty)
        stream.noticeChanges(at: now + .seconds(8))
        try await waitFor { !working }
        #expect(comparisons.count == 2 && comparisons.last?.earlier == a)
        #expect(shown == [c])
    }

    @Test func quietPacketsCannotLaunchOrDrainAnotherPreview() async throws {
        var resume: CheckedContinuation<Void, Never>?
        var stages = [LiveWindow.Stage]()
        var working = false
        let stream = LocalStream { input, _ in
            stages.append(input.stage)
            if stages.count == 1 { await withCheckedContinuation { resume = $0 } }
            return LiveResult(heard: "", action: nil)
        }
        defer {
            stream.stop()
            resume?.resume()
        }
        stream.onWorking = { working = $0 }
        stream.frame(a)
        for _ in 0..<18 { stream.append(packet, level: 1) }
        try await waitFor { resume != nil }
        for _ in 0..<25 { stream.append(packet, level: 1) }
        stream.append(packet, level: 0)
        resume?.resume()
        resume = nil
        try await waitFor { !working }
        #expect(stages == [.preview])
        for _ in 0..<9 { stream.append(packet, level: 0) }
        try await waitFor { !working }
        #expect(stages == [.preview, .final])
    }

    @Test func finalCancelsASlowPreviewWithoutRestartingSpeech() async throws {
        var speech = 0
        var started = false
        var cancelled = false
        var results = [LiveWindow]()
        let stream = LocalStream { input, _ in
            if input.stage == .preview {
                started = true
                do { try await Task.sleep(for: .seconds(15)) } catch {
                    cancelled = Task.isCancelled
                    throw error
                }
            }
            return LiveResult(heard: "Read the number", action: .answer("83"))
        }
        defer { stream.stop() }
        stream.onSpeech = { speech += 1 }
        stream.onResult = { input, _ in results.append(input) }
        stream.frame(a)
        for _ in 0..<18 { stream.append(packet, level: 1) }
        try await waitFor { started }
        stream.frame(b)
        for _ in 0..<10 { stream.append(packet, level: 0) }
        try await waitFor { cancelled && !results.isEmpty }
        let final = try #require(results.first)
        #expect(results.count == 1 && speech == 1 && final.stage == .final)
        #expect(final.jpeg == b && final.earlier == a && final.pcm.count == 28 * packet.count)
    }
}
