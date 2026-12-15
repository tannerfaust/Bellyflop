import AVFoundation

/// Explicit speaker-to-microphone check. Requires an existing microphone grant.
/// Returns only in-memory mono PCM16LE at 16 kHz, including room tone and the speech tail.
@MainActor
public enum AcousticCheck {
    public static func run() async throws -> Data {
        let microphone = LiveMicrophone {
            guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
                throw VoiceError("Allow Microphone access before starting the sound check.")
            }
        }
        return try await run(microphone: microphone, speaker: LiveSpeaker(language: "en-US"))
    }

    static func run(microphone: LiveMicrophone, speaker: LiveSpeaker, timeout: Duration = .seconds(10))
        async throws -> Data
    {
        try Task.checkCancellation()
        let (events, sink) = AsyncStream.makeStream(
            of: LiveMicrophoneEvent.self, bufferingPolicy: .bufferingNewest(8))
        let deadline = Task {
            try await Task.sleep(for: timeout)
            sink.finish()
        }
        defer {
            deadline.cancel()
            microphone.onEvent = { _ in }
            microphone.stop()
            speaker.stop()
            sink.finish()
        }
        microphone.onEvent = { sink.yield($0) }
        microphone.start()

        var pcm = Data()
        var room: [Double] = []
        var threshold = 0.0
        var audible = 0
        var heardPlayback = false
        var tail = 0
        for await event in events {
            try Task.checkCancellation()
            switch event {
            case .failure(let message): throw VoiceError(message)
            case .listening: continue
            case .audio(let bytes, let level):
                guard bytes.count == 1920, (0...1).contains(level) else {
                    throw VoiceError("The microphone delivered invalid sound check data.")
                }
                pcm.append(bytes)
                // Six 60 ms packets establish the room level before speech starts.
                if room.count < 6 {
                    room.append(level)
                    if room.count == 6 {
                        threshold = max(0.1, room.sorted()[2] + 0.07)
                        speaker.speak("Which color is the button?")
                    }
                    continue
                }
                if speaker.isPlaying {
                    heardPlayback = true
                    tail = 0
                    if level >= threshold { audible += 1 }
                } else if heardPlayback {
                    tail += 1
                }
                if tail >= 8 {
                    guard pcm.count >= 32_000, audible >= 4 else {
                        throw VoiceError("The test phrase was too quiet. Check your speakers and microphone.")
                    }
                    return pcm
                }
                // Never retain more than six seconds, even if speech or the device stalls.
                if pcm.count >= 6 * 32_000 { throw VoiceError("The test phrase didn’t finish in time.") }
            }
        }
        try Task.checkCancellation()
        throw VoiceError("The sound check timed out. Check your speakers and microphone.")
    }
}
