import Foundation
import Testing

@testable import Bellyflop
@testable import Voice

private final class PendingInput: LiveMicrophoneSource {
    let starts = AsyncStream.makeStream(of: AsyncStream<LiveMicrophoneEvent>.Continuation.self)
    func start(sink: AsyncStream<LiveMicrophoneEvent>.Continuation) {
        sink.yield(.listening(true))
        starts.continuation.yield(sink)
    }
    func stop() {}
}

@MainActor @Suite(.timeLimit(.minutes(1))) struct LiveStatusTests {
    @Test func unmuteWaitsForAuthorizationThenAudioBeforeOfferingVoice() async throws {
        let source = PendingInput()
        let permission = AsyncStream.makeStream(of: CheckedContinuation<Void, Never>.self)
        let mic = LiveMicrophone(source: source) {
            await withCheckedContinuation { permission.continuation.yield($0) }
        }
        let session = LiveSession.sample(muted: true, microphone: mic)
        defer { session.end() }
        var prompts = permission.stream.makeAsyncIterator()
        var starts = source.starts.stream.makeAsyncIterator()
        session.toggleMicrophone()
        let grant = try #require(await prompts.next())
        #expect(!session.acceptsVoice && !session.muted)
        #expect(!session.microphoneStalled(at: .now + .seconds(5)))
        grant.resume()
        let sink = try #require(await starts.next())
        for _ in 0..<100 where !mic.isListening { try await Task.sleep(for: .milliseconds(2)) }
        try #require(mic.isListening)
        #expect(!session.acceptsVoice && session.displayStatus != "Listening")
        #expect(session.microphoneStalled(at: .now + .seconds(5)))
        sink.yield(.audio(Data(count: 1920), 0.2))
        for _ in 0..<100 where session.level == 0 { try await Task.sleep(for: .milliseconds(2)) }
        #expect(session.level == 0.2 && session.acceptsVoice && session.displayStatus == "Listening")
        #expect(!session.microphoneStalled(at: .now))
        session.toggleMicrophone()
        #expect(!session.acceptsVoice && !session.microphoneStalled(at: .now + .seconds(5)))
    }

    @Test func speechGateAndStatusAgreeThroughPlaybackAndCooldown() {
        let session = LiveSession.sample()
        let now = ContinuousClock.now
        #expect(session.acceptsVoice && session.displayStatus == "Listening")
        session.updatePlaybackGate(playing: true, at: now)
        #expect(!session.acceptsVoice && session.speechSuppressed && session.listening)
        #expect(session.displayStatus == "Voice paused · Screen on")
        session.updatePlaybackGate(playing: true, at: now + .milliseconds(100))
        session.updatePlaybackGate(playing: false, at: now + .milliseconds(359))
        #expect(!session.acceptsVoice)
        session.updatePlaybackGate(playing: false, at: now + .milliseconds(360))
        #expect(session.acceptsVoice && session.displayStatus == "Listening")
        session.updatePlaybackGate(playing: true, at: now + .seconds(1))
        session.end()
        #expect(!session.speechSuppressed && !session.acceptsVoice)
    }

    @Test func mutedOrSuppressedAudioDoesNotDisableTypingOrImplySharingStopped() {
        let app = AppModel(preview: true)
        app.draft = "Find: unfinished"
        for muted in [true, false] {
            let session = LiveSession.sample(muted: muted, working: true)
            defer { session.end() }
            app.live = session
            if !muted { session.updatePlaybackGate(playing: true, at: .now) }
            #expect(app.draft.isEmpty && !app.canSubmitDraft)
            app.editDraft("What changed?")
            #expect(app.canSubmitDraft && !session.acceptsVoice)
            #expect(session.displayStatus == (muted ? "Mic off · Screen on" : "Voice paused · Screen on"))
            app.editDraft("")
            app.live = nil
            #expect(app.draft == "Find: unfinished")
        }
    }
}
