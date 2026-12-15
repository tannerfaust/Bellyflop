import AVFoundation
import Testing

@testable import Voice

/// Capture scheduled buffers and completion callbacks without constructing an audio engine.
@MainActor
final class BufferedOutput: LiveSpeakerOutput {
    var buffers: [AVAudioPCMBuffer] = []
    var completions: [@MainActor @Sendable () -> Void] = []
    var spoken: String?
    var isSpeaking: Bool { spoken != nil }
    var pauses = 0
    var fail = false

    func enqueue(_ buffer: AVAudioPCMBuffer, played: @escaping @MainActor @Sendable () -> Void) throws {
        if fail { throw VoiceError("Disconnected") }
        buffers.append(buffer)
        completions.append(played)
    }

    func speak(_ text: String) { spoken = text }
    func pause() { pauses += 1 }
    func stop() { spoken = nil }
}

@MainActor
@Suite("Live audio replies")
struct LiveSpeakerTests {
    @Test func convertsSignedPCMPreciselyAndPausesOnlyAfterPlayback() throws {
        let output = BufferedOutput()
        let speaker = LiveSpeaker(output: output)
        #expect(!speaker.isPlaying)
        let pcm = Data([99, 0, 0x80, 0xFF, 0xFF, 0, 0, 0, 0x40, 0xFF, 0x7F]).dropFirst()
        try speaker.play(pcm)
        let buffer = try #require(output.buffers.first)
        #expect(buffer.format.sampleRate == 24_000)
        #expect(buffer.format.channelCount == 1)
        #expect(buffer.frameLength == 5)
        let samples = try #require(buffer.floatChannelData?[0])
        let expected: [Float] = [-1, -1 / 32768, 0, 0.5, 32767 / 32768]
        #expect(Array(UnsafeBufferPointer(start: samples, count: 5)) == expected)
        try speaker.play(pcm)
        #expect(speaker.isPlaying)
        output.completions[0]()
        #expect(speaker.isPlaying)
        #expect(output.pauses == 0)
        output.completions[1]()
        #expect(!speaker.isPlaying)
        #expect(output.pauses == 1)
    }

    @Test func interruptsDropOldCallbacksAndProtectNewBudget() throws {
        let output = BufferedOutput()
        let speaker = LiveSpeaker(output: output, maxBufferedSeconds: 0.1)
        let full = Data(repeating: 0, count: 4_800)
        try speaker.play(full)
        speaker.stop()
        #expect(!speaker.isPlaying)
        try speaker.play(full)
        output.completions[0]()
        #expect(speaker.isPlaying)
        #expect(throws: VoiceError.self) { try speaker.play(Data([0, 0])) }
        output.completions[1]()
        #expect(!speaker.isPlaying)
        try speaker.play(full)
        speaker.stop()
        speaker.stop()
        #expect(!speaker.isPlaying)
    }

    @Test func rejectsMalformedAndExcessiveAudioBeforeEnqueue() throws {
        let output = BufferedOutput()
        let speaker = LiveSpeaker(output: output, maxBufferedSeconds: .infinity)
        for data in [Data(), Data([1]), Data(repeating: 1, count: 6 * 48_000 + 2)] {
            #expect(throws: VoiceError.self) { try speaker.play(data) }
        }
        #expect(output.buffers.isEmpty)
        #expect(!speaker.isPlaying)
        for _ in 0..<256 { try speaker.play(Data([0, 0])) }
        #expect(throws: VoiceError.self) { try speaker.play(Data([0, 0])) }
        output.completions[0]()
        try speaker.play(Data([0, 0]))
        speaker.stop()
    }

    @Test func localSpeechInterruptsPCMAndViceVersa() throws {
        let output = BufferedOutput()
        let speaker = LiveSpeaker(output: output)
        try speaker.play(Data([0, 1]))
        speaker.speak("  One reply  ")
        output.completions[0]()
        #expect(output.spoken == "One reply")
        #expect(speaker.isPlaying)
        #expect(output.pauses == 0)
        speaker.speak(String(repeating: "A", count: 2100))
        #expect(output.spoken?.count == 2000)
        try speaker.play(Data([1, 0]))
        #expect(!output.isSpeaking)
        speaker.speak("    ")
        #expect(!speaker.isPlaying)
    }

    @Test func playbackFailuresReleasePendingBudget() throws {
        let output = BufferedOutput()
        let speaker = LiveSpeaker(output: output, maxBufferedSeconds: 0.1)
        try speaker.play(Data([0, 0]))
        output.fail = true
        #expect(throws: VoiceError.self) { try speaker.play(Data([0, 0])) }
        #expect(!speaker.isPlaying)
        output.fail = false
        try speaker.play(Data(repeating: 0, count: 4800))
        #expect(speaker.isPlaying)
        speaker.stop()
    }
}
