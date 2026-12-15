import Foundation
import Testing

@testable import Voice

private final class SimulatedLiveInput: LiveMicrophoneSource {
    let starts = AsyncStream.makeStream(of: AsyncStream<LiveMicrophoneEvent>.Continuation.self)
    let stops = AsyncStream.makeStream(of: Void.self)
    let initialBurst: Int

    init(initialBurst: Int = 0) {
        self.initialBurst = initialBurst
    }

    func start(sink: AsyncStream<LiveMicrophoneEvent>.Continuation) {
        sink.yield(.listening(true))
        for index in 0..<initialBurst {
            sink.yield(.audio(Data([UInt8(index)]), 0.5))
        }
        starts.continuation.yield(sink)
    }

    func stop() {
        stops.continuation.yield(())
    }
}

@MainActor
@Suite("Live microphone lifecycle", .timeLimit(.minutes(1)))
struct LiveMicrophoneTests {
    @Test(arguments: [false, true])
    func acousticCheckRequiresAnAudibleResponseAndKeepsTheTail(audible: Bool) async throws {
        let input = SimulatedLiveInput()
        let mic = LiveMicrophone(source: input) {}
        let output = BufferedOutput()
        let speaker = LiveSpeaker(output: output)
        var starts = input.starts.stream.makeAsyncIterator()
        let check = Task {
            try await AcousticCheck.run(microphone: mic, speaker: speaker, timeout: .seconds(3))
        }
        let sink = try #require(await starts.next())
        var playbackPackets = 0
        for index in 0..<60 {
            if let phrase = output.spoken {
                #expect(phrase == "Which color is the button?")
                #expect(index >= 6)
                playbackPackets += 1
                if playbackPackets == 20 { output.stop() }
            }
            let loud = audible && output.isSpeaking
            sink.yield(.audio(Data(repeating: loud ? 42 : 0, count: 1920), loud ? 0.8 : 0))
            try await Task.sleep(for: .milliseconds(3))
            if !mic.isListening && index >= 6 { break }
        }
        if audible {
            let bytes = try await check.value
            #expect((32_000...192_000).contains(bytes.count))
            #expect(bytes.prefix(6 * 1920) == Data(count: 6 * 1920))
            #expect(bytes.contains(42))
            #expect(bytes.suffix(8 * 1920) == Data(count: 8 * 1920))
        } else {
            await #expect(throws: VoiceError.self) { try await check.value }
        }
        #expect(playbackPackets == 20)
        #expect(!mic.isListening && !speaker.isPlaying)
    }

    @Test func acousticCheckTimesOutAndCancelsWithoutLeavingCaptureOpen() async throws {
        let input = SimulatedLiveInput()
        let mic = LiveMicrophone(source: input) {}
        let speaker = LiveSpeaker(output: BufferedOutput())
        var starts = input.starts.stream.makeAsyncIterator()
        await #expect(throws: VoiceError.self) {
            try await AcousticCheck.run(microphone: mic, speaker: speaker, timeout: .milliseconds(50))
        }
        #expect(!mic.isListening)
        _ = try #require(await starts.next())
        let check = Task { try await AcousticCheck.run(microphone: mic, speaker: speaker) }
        _ = try #require(await starts.next())
        check.cancel()
        await #expect(throws: CancellationError.self) { try await check.value }
        #expect(!mic.isListening && !speaker.isPlaying)
    }

    @Test func slowConsumerKeepsOnlyLatestPacketsAndStillHearsStart() async throws {
        let input = SimulatedLiveInput(initialBurst: 12)
        let mic = LiveMicrophone(source: input) {}
        let events = AsyncStream.makeStream(of: LiveMicrophoneEvent.self)
        mic.onEvent = { events.continuation.yield($0) }
        var received = events.stream.makeAsyncIterator()
        mic.start()
        mic.start()
        #expect(await received.next() == .listening(true))
        #expect(mic.isListening)
        for index in 8..<12 {
            #expect(await received.next() == .audio(Data([UInt8(index)]), 0.5))
        }
        mic.stop()
        mic.stop()
        #expect(!mic.isListening)
        #expect(await received.next() == .listening(false))
        input.starts.continuation.finish()
        var starts = input.starts.stream.makeAsyncIterator()
        #expect(await starts.next() != nil)
        #expect(await starts.next() == nil)
    }

    @Test func stoppingAndRestartingIgnoresOldAudioAndReportsCurrentFailure() async throws {
        let input = SimulatedLiveInput()
        let mic = LiveMicrophone(source: input) {}
        let events = AsyncStream.makeStream(of: LiveMicrophoneEvent.self)
        mic.onEvent = { events.continuation.yield($0) }
        var received = events.stream.makeAsyncIterator()
        var starts = input.starts.stream.makeAsyncIterator()
        mic.start()
        let old = try #require(await starts.next())
        #expect(await received.next() == .listening(true))
        old.yield(.audio(Data([0]), 1))
        mic.stop()
        #expect(await received.next() == .listening(false))
        mic.start()
        let current = try #require(await starts.next())
        old.yield(.failure("Stale"))
        current.yield(.audio(Data([1]), 0.9))
        current.yield(.failure("Disconnected"))
        #expect(await received.next() == .listening(true))
        #expect(await received.next() == .audio(Data([1]), 0.9))
        #expect(await received.next() == .listening(false))
        #expect(await received.next() == .failure("Disconnected"))
        #expect(!mic.isListening)
    }

    @Test func cancelledAuthorizationNeverStartsCapture() async throws {
        let prompts = AsyncStream.makeStream(of: CheckedContinuation<Void, Never>.self)
        let input = SimulatedLiveInput()
        let mic = LiveMicrophone(source: input) {
            await withCheckedContinuation { prompts.continuation.yield($0) }
        }
        var pending = prompts.stream.makeAsyncIterator()
        mic.start()
        let first = try #require(await pending.next())
        mic.stop()
        first.resume()
        mic.start()
        let second = try #require(await pending.next())
        second.resume()
        var starts = input.starts.stream.makeAsyncIterator()
        _ = try #require(await starts.next())
        mic.stop()
        input.starts.continuation.finish()
        #expect(await starts.next() == nil)
    }

    @Test func deniedAuthorizationNeverStartsCapture() async {
        let input = SimulatedLiveInput()
        let mic = LiveMicrophone(source: input) { throw VoiceError("Denied") }
        let events = AsyncStream.makeStream(of: LiveMicrophoneEvent.self)
        mic.onEvent = { events.continuation.yield($0) }
        var received = events.stream.makeAsyncIterator()
        mic.start()
        #expect(await received.next() == .listening(false))
        #expect(await received.next() == .failure("Denied"))
        input.starts.continuation.finish()
        var starts = input.starts.stream.makeAsyncIterator()
        #expect(await starts.next() == nil)
    }
}
