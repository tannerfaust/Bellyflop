import AVFoundation
import Testing

@testable import Voice

@Suite("Audio during Speech finalization")
struct PendingSpeechAudioTests {
    @Test(arguments: [2, 5, 10, 20])
    func retainsBothEndsOfTheNextPhrase(_ milliseconds: Int) throws {
        var pending = PendingSpeechAudio()
        let count = 2_000 / milliseconds
        let frames = milliseconds * 192
        let first = try AudioFixture.device(rate: 192_000, frames: frames, channels: 2) { _, _ in 0.2 }
        let gap = try AudioFixture.device(rate: 192_000, frames: frames, channels: 2) { _, _ in 0 }
        let last = try AudioFixture.device(rate: 192_000, frames: frames, channels: 2) { _, _ in -0.2 }
        try pending.append(first)
        for _ in 0..<(count - 2) { try pending.append(gap) }
        try pending.append(last)
        var received: [CMSampleBuffer] = []
        pending.replay { received.append($0) }
        pending.replay { received.append($0) }
        #expect(received.count == count)
        #expect(received.first === first)
        #expect(received.last === last)
    }

    @Test func resetAndReplayReleaseBothBudgets() throws {
        var pending = PendingSpeechAudio()
        let old = try AudioFixture.mono(Array(repeating: 1, count: 2_048))
        for _ in 0..<1_024 { try pending.append(old) }
        pending.removeAll()
        let next = try AudioFixture.mono(Array(repeating: 2, count: 2_048))
        for _ in 0..<1_024 { try pending.append(next) }
        var replayed: [CMSampleBuffer] = []
        pending.replay { replayed.append($0) }
        #expect(replayed.count == 1_024)
        #expect(replayed.allSatisfy { $0 === next })
        try pending.append(old)
    }

    @Test func excessBytesOrCallbacksRejectTheWholePhrase() throws {
        for (frames, count) in [(80, 1_024), (4_096, 512)] {
            var pending = PendingSpeechAudio()
            let buffer = try AudioFixture.mono(Array(repeating: 0, count: frames))
            for _ in 0..<count { try pending.append(buffer) }
            #expect(throws: VoiceError.self) { try pending.append(buffer) }
            pending.replay { _ in Issue.record("Replayed a truncated phrase") }
        }
    }
}
