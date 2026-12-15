import Flight
import Foundation
import Testing

@testable import Bellyflop

@MainActor @Suite(.timeLimit(.minutes(1)))
struct LiveQueuedPreviewTests {
    @Test(arguments: [true, false])
    func queuedPreviewUsesTheCurrentScreenWhenItStarts(returnToStart: Bool) async throws {
        let start = Data([1])
        let middle = Data([2])
        let current = returnToStart ? start : Data([3])
        let packet = Data(repeating: 9, count: LiveWindows.packetSize)
        let blocked = AsyncStream.makeStream(of: CheckedContinuation<Void, Never>.self)
        let idle = AsyncStream.makeStream(of: Void.self)
        var calls = [LiveWindow]()
        var shown = [Data]()
        let stream = LocalStream { input, history in
            #expect(history.isEmpty)
            calls.append(input)
            if calls.count == 1 {
                await withCheckedContinuation { blocked.continuation.yield($0) }
            }
            return LiveResult(heard: "Which screen?", action: .answer("Current"))
        }
        defer { stream.stop() }
        stream.onResult = { input, _ in shown.append(input.jpeg) }
        stream.onWorking = { busy in
            if !busy && !calls.isEmpty { idle.continuation.yield(()) }
        }
        var gates = blocked.stream.makeAsyncIterator()
        var drained = idle.stream.makeAsyncIterator()
        stream.frame(start)
        for _ in 0..<18 { stream.append(packet, level: 1) }
        let release = try #require(await gates.next())
        stream.frame(middle)
        for _ in 0..<25 { stream.append(packet, level: 1) }
        stream.frame(current)
        stream.append(Data(repeating: 8, count: packet.count), level: 1)
        release.resume()
        _ = await drained.next()

        try #require(calls.count == 2)
        let preview = calls[1]
        #expect(preview.stage == .preview && preview.jpeg == current)
        #expect(preview.earlier == (returnToStart ? nil : start) && preview.intermediate == nil)
        #expect(preview.pcm == Data(repeating: 9, count: 43 * packet.count))
        #expect(shown == (returnToStart ? [start, current] : [current]))

        for _ in 0..<10 { stream.append(Data(count: packet.count), level: 0) }
        _ = await drained.next()
        let final = try #require(calls.last)
        #expect(final.stage == .final && final.turn == preview.turn && final.jpeg == current)
        #expect(final.earlier == start && final.intermediate == middle)
        #expect(final.pcm.count == 54 * packet.count && final.pcm[43 * packet.count] == 8)
    }

    @Test func singleFrameRefreshKeepsItsImageBudgetAndStop() async throws {
        let packet = Data(repeating: 5, count: LiveWindows.packetSize)
        let blocked = AsyncStream.makeStream(of: CheckedContinuation<Void, Never>.self)
        let idle = AsyncStream.makeStream(of: Void.self)
        var calls = [LiveWindow]()
        var heard = [String]()
        let stream = LocalStream { input, _ in
            calls.append(input)
            await withCheckedContinuation { blocked.continuation.yield($0) }
            return LiveResult(heard: calls.count == 2 ? "Stop listening." : "Read this", action: nil)
        }
        defer { stream.stop() }
        stream.onResult = { _, result in heard.append(result.heard) }
        stream.onWorking = { busy in
            if !busy && !calls.isEmpty { idle.continuation.yield(()) }
        }
        var gates = blocked.stream.makeAsyncIterator()
        var drained = idle.stream.makeAsyncIterator()
        stream.frame(Data([1]))
        for _ in 0..<18 { stream.append(packet, level: 1) }
        let first = try #require(await gates.next())
        for _ in 0..<25 { stream.append(packet, level: 1) }
        stream.frame(Data([2]))
        first.resume()
        let second = try #require(await gates.next())
        stream.frame(Data([3]))
        second.resume()
        _ = await drained.next()
        let preview = try #require(calls.last)
        #expect(preview.jpeg == Data([2]) && preview.earlier == nil && preview.intermediate == nil)
        #expect(preview.pcm == Data(repeating: 5, count: 43 * packet.count))
        #expect(heard == ["Stop listening."])
    }
}
