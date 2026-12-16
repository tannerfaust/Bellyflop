import Flight
import Foundation
import Testing
import os

@testable import Bellyflop

/// One synthetic 61-to-83 turn. Record timing and verdicts only, never model or media content.
@MainActor final class LiveReplyTiming {
    private let tick: @Sendable () -> Int
    private var zero: Int?
    private var ms: Int { zero.map { tick() - $0 } ?? 0 }
    private var detector = LiveWindows()
    private var queued = [Int: Int]()
    private var log = [String]()
    private var correct = false
    private var onset: Int?
    private(set) var endpoint: Int?
    private var firstReply: Int?
    private var final: Int?
    private(set) var speechEnd: Int?
    private(set) var firstCorrect: Int?
    private(set) var rollbacks = 0
    private(set) var active = 0
    private(set) var cancelTail: Int?
    private(set) var previews = 0
    private(set) var changed: Int?
    private(set) var padding: Int?
    private(set) var aborted: Int?

    init(tick: @escaping @Sendable () -> Int = { Int(DispatchTime.now().uptimeNanoseconds / 1_000_000) }) {
        self.tick = tick
        detector.frame(Data([0]))
    }

    func screenChanged() { changed = ms }
    func abort() { aborted = ms }

    /// Mirror the exact endpoint policy with a dummy image. PCM length identifies each
    /// snapshot within this single utterance, including windows replaced before they start.
    func packet(_ bytes: Data, level: Double, padded: Bool = false) {
        if zero == nil { zero = tick() }
        let t = ms
        if padded && padding == nil { padding = t }
        if let due = detector.append(bytes, level: level) {
            queued[due.pcm.count] = t
            #expect(due.turn == 1, "The timing fixture requires one uninterrupted spoken turn.")
            if due.stage == .final { endpoint = t }
        }
        if detector.canPreview {
            if onset == nil { onset = t }
            speechEnd = nil
        } else if onset != nil && speechEnd == nil {
            speechEnd = t
        }
    }

    func measure(_ window: LiveWindow, _ run: @MainActor () async throws -> LiveResult) async rethrows
        -> LiveResult
    {
        let start = ms
        let due = queued.removeValue(forKey: window.pcm.count)
        #expect(due != nil)
        let cancelled = OSAllocatedUnfairLock(initialState: Int?.none)
        let clock = tick
        let origin = zero ?? 0
        active += 1
        if window.stage == .preview { previews += 1 }
        defer {
            let end = ms
            active -= 1
            let cancel = cancelled.withLock { $0 }
            if let cancel { cancelTail = max(cancelTail ?? 0, end - cancel) }
            log.append(
                "stage=\(window.stage) pcm=\(window.pcm.count / 32) due=\(due ?? -1) "
                    + "start=\(start) end=\(end) cancel=\(cancel ?? -1)"
            )
        }
        return try await withTaskCancellationHandler {
            try await run()
        } onCancel: {
            cancelled.withLock { $0 = clock() - origin }
        }
    }

    /// Only changes to panel reply state count. An ignored preview preserves the last reply.
    func published(_ stage: LiveWindow.Stage, text: String, answer: Bool, current: Bool) {
        guard stage == .final || (stage == .preview && answer) else { return }
        let t = ms
        if stage == .final { final = t }
        var value = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !value.isEmpty && firstReply == nil { firstReply = t }
        if value.last == "." { value.removeLast() }
        let match =
            current && answer
            && [
                "83", "the number is 83", "the number on the button is 83",
                "the number inside the button is 83",
            ].contains(value)
        if match && firstCorrect == nil { firstCorrect = t }
        if correct && !match { rollbacks += 1 }
        correct = match
        log.append("publish=\(t) stage=\(stage) current=\(current) correct=\(match)")
    }

    var correctWhileSpeaking: Bool {
        guard let firstCorrect, let speechEnd else { return false }
        return firstCorrect < speechEnd
    }

    func report() {
        let reaction = changed.flatMap { frame in firstCorrect.map { $0 - frame } }
        let wait = final.flatMap { end in speechEnd.map { end - $0 } }
        for row in log { print("Live timing ms " + row) }
        print(
            "Live timing ms origin=firstPacket onset=\(onset ?? -1) change=\(changed ?? -1)",
            "speechEnd=\(speechEnd ?? -1) padding=\(padding ?? -1) endpoint=\(endpoint ?? -1)",
            "first=\(firstReply ?? -1) correct=\(firstCorrect ?? -1) afterChange=\(reaction ?? -1)",
            "early=\(correctWhileSpeaking) rollbacks=\(rollbacks) final=\(final ?? -1) wait=\(wait ?? -1)",
            "maxCancelTail=\(cancelTail ?? -1) active=\(active) unstarted=\(queued.count)",
            "aborted=\(aborted ?? -1)"
        )
    }
}

@MainActor @Suite(.timeLimit(.minutes(1))) struct LiveReplyTimingTests {
    @Test func onlyCurrentUnambiguousAnswersCount() {
        let clock = OSAllocatedUnfairLock(initialState: 100)
        let trace = LiveReplyTiming { clock.withLock { $0 } }
        let packet = Data(count: LiveWindows.packetSize)
        trace.packet(packet, level: 1)
        func show(_ text: String, current: Bool = true, final: Bool = false) {
            trace.published(final ? .final : .preview, text: text, answer: true, current: current)
        }
        show("83", current: false)
        for text in ["61 and 83", "183", "Not 83.", "83?", "-83", "Maybe 83", "83.0"] { show(text) }
        trace.published(.preview, text: "83", answer: false, current: true)
        #expect(trace.firstCorrect == nil)
        clock.withLock { $0 = 250 }
        show("The number inside the button is 83.")
        trace.published(.preview, text: "83", answer: false, current: true)
        show(" 83. ")
        #expect(trace.firstCorrect == 150 && trace.rollbacks == 0)
        show("61 or 83")
        show("61")
        show("83")
        show("", final: true)
        #expect(trace.rollbacks == 2 && trace.firstCorrect == 150)
    }

    @Test func anInternalPauseDoesNotEndTheQuestion() {
        let clock = OSAllocatedUnfairLock(initialState: 0)
        let trace = LiveReplyTiming { clock.withLock { $0 } }
        let packet = Data(count: LiveWindows.packetSize)
        for i in 0..<40 {
            clock.withLock { $0 = 60 * i }
            let quiet = (20..<24).contains(i) || i >= 30
            trace.packet(packet, level: quiet ? 0 : 1)
            if i == 21 { trace.published(.preview, text: "83", answer: true, current: true) }
        }
        #expect(trace.firstCorrect == 1_260 && trace.correctWhileSpeaking)
        #expect(trace.speechEnd == 1_800 && trace.endpoint == 2_340)
    }

    @Test(arguments: [true, false])
    func cancelledPredictionHasATailEvenAfterIdle(stop: Bool) async throws {
        let clock = OSAllocatedUnfairLock(initialState: 0)
        let trace = LiveReplyTiming { clock.withLock { $0 } }
        let gates = AsyncStream.makeStream(of: CheckedContinuation<Void, Never>.self)
        let ended = AsyncStream.makeStream(of: Void.self)
        let stream = LocalStream { input, _ in
            if input.stage == .typed { return LiveResult(heard: "New", action: .answer("New")) }
            defer { ended.continuation.yield(()) }
            return await trace.measure(input) {
                await withCheckedContinuation { gates.continuation.yield($0) }
                return LiveResult(heard: "Old", action: .answer("83"))
            }
        }
        defer { stream.stop() }
        let replies = AsyncStream.makeStream(of: String.self)
        stream.onResult = { _, result in replies.continuation.yield(result.heard) }
        stream.frame(Data([1]))
        let packet = Data(count: LiveWindows.packetSize)
        for _ in 0..<18 {
            trace.packet(packet, level: 1)
            stream.append(packet, level: 1)
        }
        var blocked = gates.stream.makeAsyncIterator()
        let resume = try #require(await blocked.next())
        clock.withLock { $0 = 300 }
        if stop { stream.stop() } else { stream.type("New") }
        var visible = replies.stream.makeAsyncIterator()
        if !stop { #expect(await visible.next() == "New") }
        #expect(trace.active == 1 && trace.cancelTail == nil)
        clock.withLock { $0 = 475 }
        resume.resume()
        var done = ended.stream.makeAsyncIterator()
        _ = await done.next()
        replies.continuation.finish()
        #expect(await visible.next() == nil)
        #expect(trace.active == 0 && trace.cancelTail == 175)
    }
}
