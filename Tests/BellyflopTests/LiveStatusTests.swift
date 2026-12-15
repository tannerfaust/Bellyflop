import Testing

@testable import Bellyflop

@MainActor @Suite struct LiveStatusTests {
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
        app.draft = "What changed?"
        for muted in [true, false] {
            let session = LiveSession.sample(muted: muted, working: true)
            defer { session.end() }
            app.live = session
            if !muted { session.updatePlaybackGate(playing: true, at: .now) }
            #expect(app.canSubmitDraft && !session.acceptsVoice)
            #expect(session.displayStatus == (muted ? "Mic off · Screen on" : "Voice paused · Screen on"))
        }
        app.live = nil
    }
}
