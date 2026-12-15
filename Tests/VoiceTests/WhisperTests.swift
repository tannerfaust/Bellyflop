import Foundation
import Testing

@testable import Voice

@Suite("Whisper")
struct WhisperTests {
    private let frameSize = WhisperSegmenter.frameSize
    private func frames(_ count: Int, value: Int16 = 0) -> [Int16] {
        (0..<(count * frameSize)).map { ($0 / 32).isMultiple(of: 2) ? value : -value }
    }

    @Test func onsetRejectsOffsetsAndIsolatedClicks() throws {
        var detector = WhisperSegmenter()
        let offset = Array(repeating: Int16(2000), count: frameSize * 30)
        #expect(try detector.append(offset).isEmpty)
        #expect(detector.level == 0)
        #expect(try detector.append(frames(40, value: 30)).isEmpty)
        for _ in 0..<10 {
            #expect(try detector.append(frames(2, value: 32000) + frames(3)).isEmpty)
        }
        #expect(try detector.append(frames(40)).isEmpty)
    }

    @Test func humAndHissDoNotInterruptOrDrownOutTheNextTurn() throws {
        var detector = WhisperSegmenter()
        let hum = (0..<WhisperSegmenter.rate).map { i in
            Int16(1800 * sin(2 * Double.pi * 50 * Double(i) / Double(WhisperSegmenter.rate)))
        }
        var seed: UInt32 = 42
        let hiss = (0..<WhisperSegmenter.rate).map { _ -> Int16 in
            seed = seed &* 1_664_525 &+ 1_013_904_223
            return Int16(truncatingIfNeeded: seed >> 16) / 15
        }
        #expect(try detector.append(hum + hiss).isEmpty)
        #expect(try detector.append(frames(6, value: 500)) == [.speechBegan])
    }

    @Test func oneOnsetBeforeEachClip() throws {
        var detector = WhisperSegmenter()
        for _ in 0..<2 {
            #expect(try detector.append(frames(3, value: 2700)).isEmpty)
            #expect(try detector.append(frames(2)).isEmpty)
            #expect(try detector.append(frames(2, value: 3000)).isEmpty)
            #expect(try detector.append(frames(1, value: 2200)) == [.speechBegan])
            #expect(try detector.append(frames(30, value: 1800)).isEmpty)
            let events = try detector.append(frames(36))
            try #require(events.count == 1)
            guard case .clip = events[0] else {
                Issue.record("Expected a completed WAV clip")
                return
            }
        }
    }

    @Test func silenceClicksAndShortPauses() throws {
        var detector = WhisperSegmenter()
        #expect(try detector.append(frames(100)).isEmpty)
        #expect(try detector.append(frames(2, value: 32000)).isEmpty)
        #expect(try detector.append(frames(40)).isEmpty)
        #expect(detector.level == 0)
        #expect(try detector.append(frames(10, value: 2900)) == [.speechBegan])
        #expect(detector.level > 0 && detector.level < 1)
        #expect(try detector.append(frames(35)).isEmpty)
        #expect(try detector.append(frames(6, value: 2900)).isEmpty)
        #expect(try detector.append(frames(36)).count == 1)
        #expect(try detector.append(frames(40)).isEmpty)
    }

    @Test func microphoneChunkSizesDoNotAffectSegmentation() throws {
        let phrase = frames(20) + frames(12, value: 2800) + frames(40)
        let source = phrase + phrase
        var single = WhisperSegmenter()
        let expected = try single.append(source)
        #expect(expected.count == 4)
        var segmented = WhisperSegmenter()
        var clips: [WhisperSegmenter.Event] = []
        for offset in stride(from: 0, to: source.count, by: 473) {
            clips += try segmented.append(source[offset..<min(source.count, offset + 473)])
        }
        #expect(clips == expected)
    }

    @Test func snapshotsArePacedAndDoNotConsumeSpeech() throws {
        var detector = WhisperSegmenter()
        let voice = frames(70, value: 1900)
        _ = try detector.append(voice.dropLast())
        #expect(detector.preview() == nil)
        _ = try detector.append(voice.suffix(1))
        #expect(detector.preview() == WhisperSegmenter.wav(voice))
        #expect(detector.preview() == nil)
        _ = try detector.append(voice)
        #expect(detector.preview() == WhisperSegmenter.wav(voice + voice))
        #expect(try detector.append(frames(36)) == [.clip(WhisperSegmenter.wav(voice + voice + frames(36)))])
        #expect(detector.preview() == nil)
        _ = try detector.append(voice)
        #expect(detector.preview() == WhisperSegmenter.wav(voice))
    }

    @Test func snapshotsSkipQuietAndSlowForLongPhrases() throws {
        var detector = WhisperSegmenter()
        _ = try detector.append(frames(55, value: 2000) + frames(18))
        #expect(detector.preview() == nil)
        _ = try detector.append(frames(300, value: 1900))
        #expect(detector.preview() != nil)
        _ = try detector.append(frames(70, value: 1800))
        #expect(detector.preview() == nil)
        _ = try detector.append(frames(70, value: 1900))
        #expect(detector.preview() != nil)
    }

    @Test func longUnbrokenNoiseIsBounded() {
        var detector = WhisperSegmenter()
        #expect(throws: VoiceError.self) { try detector.append(frames(1401, value: 3000)) }
    }

    @Test func waveHeaderAndSamples() {
        let bytes = WhisperSegmenter.wav([0, 1, -1, 0x0201])
        #expect(bytes.prefix(4) == Data("RIFF".utf8))
        #expect(bytes[4] == 44)
        #expect(bytes[8..<16] == Data("WAVEfmt ".utf8))
        #expect(bytes[24..<28] == Data([0x80, 0x3e, 0, 0]))
        #expect(bytes[36..<40] == Data("data".utf8))
        #expect(bytes[40] == 8)
        #expect(bytes.suffix(8) == Data([0, 0, 1, 0, 255, 255, 1, 2]))
    }

    @Test func ignoresNonSpeechAndJoinsSegments() {
        #expect(WhisperCLI.words(Data("\n[BLANK_AUDIO]\n(music)\r".utf8)) == nil)
        #expect(WhisperCLI.words(Data("…\n....\n".utf8)) == nil)
        #expect(WhisperCLI.words(Data("…\n打开\n2".utf8)) == "打开 2")
        #expect(WhisperCLI.words(Data([0xff])) == nil)
        #expect(WhisperCLI.words(Data("  Open\n Notes.  \n".utf8)) == "Open Notes.")
    }

    @Test func rejectsUntrustedExecutablesAndRemoteModels() {
        let local = URL(fileURLWithPath: "/tmp/sample.bin")
        let arbitrary = WhisperCLI(executable: URL(fileURLWithPath: "/bin/sh"), model: local, language: "en")
        #expect(throws: VoiceError.self) { try arbitrary.validate() }
        let fake = WhisperCLI(
            executable: URL(fileURLWithPath: "/tmp/whisper-cli"), model: local, language: "en")
        #expect(throws: VoiceError.self) { try fake.validate() }
        let remote = WhisperCLI(
            executable: URL(fileURLWithPath: "/opt/homebrew/bin/whisper-cli"),
            model: URL(string: "https://example.invalid/model.bin")!, language: "auto")
        #expect(throws: VoiceError.self) { try remote.validate() }
    }

    @Test func argumentsAreFixedAndModelPathIsOneArgument() {
        let cli = WhisperCLI(
            executable: URL(fileURLWithPath: "/opt/homebrew/bin/whisper-cli"),
            model: URL(fileURLWithPath: "/Models With Spaces/base.bin"), language: "EN")
        #expect(
            cli.arguments == [
                "-m", "/Models With Spaces/base.bin", "-l", "en",
                "-nt", "-np", "-sns", "-of", "/dev/null", "-f", "-",
            ])
    }

    /// Optional integration fixture, generated with say and afconvert. No microphone access.
    @Test(
        .enabled(if: ProcessInfo.processInfo.environment["BELLYFLOP_WHISPER_CLI"] != nil),
        .timeLimit(.minutes(2)))
    func whisperSyntheticWAV() async throws {
        let env = ProcessInfo.processInfo.environment
        let executable = URL(fileURLWithPath: try #require(env["BELLYFLOP_WHISPER_CLI"]))
        let model = URL(fileURLWithPath: try #require(env["BELLYFLOP_WHISPER_MODEL"]))
        let fixture = URL(fileURLWithPath: try #require(env["BELLYFLOP_WHISPER_WAV"]))
        let cli = WhisperCLI(executable: executable, model: model, language: "auto", bundled: executable)
        let data = try Data(contentsOf: fixture)
        let header = try #require(data.range(of: Data("data".utf8)))
        let start = header.upperBound + 4
        try #require(start < data.count)
        let samples: [Int16] = data.withUnsafeBytes { bytes in
            stride(from: start, to: data.count - 1, by: 2).map {
                bytes.loadUnaligned(fromByteOffset: $0, as: Int16.self)
            }
        }
        var detector = WhisperSegmenter()
        let split = 2 * WhisperSegmenter.rate
        // Simulate a 48 kHz stereo device carrying speech on its second channel. This
        // traverses the same frame copies, downmix and resampler as live capture.
        var converter = MicrophonePCM()
        var converted: [Int16] = []
        for offset in stride(from: 0, to: samples.count * 3, by: 1024) {
            let input = try AudioFixture.device(
                rate: 48_000, frames: min(1024, samples.count * 3 - offset), channels: 2
            ) { frame, channel in
                channel == 0 ? 0 : Float(samples[(offset + frame) / 3]) / 32768
            }
            converted += try converter.samples(input)
        }
        var events = try detector.append(converted.prefix(split))
        let snapshot = detector.preview()
        let preview = try #require(snapshot)
        let hypothesis = try await cli.transcribe(preview)
        #expect(hypothesis?.localizedCaseInsensitiveContains("open") == true)
        events += try detector.append(converted.dropFirst(split) + frames(40))
        try #require(events.count == 2)
        #expect(events.first == .speechBegan)
        guard case .clip(let clip) = events[1] else {
            Issue.record("Expected a completed WAV clip after speech onset")
            return
        }
        let words = try await cli.transcribe(clip)
        #expect(words?.localizedCaseInsensitiveContains("calculator") == true)

        let longClip = WhisperSegmenter.wav(frames(1300, value: 2000))
        let task = Task { try await cli.transcribe(longClip) }
        try await Task.sleep(for: .milliseconds(20))
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
    }
}
