import Foundation
import Testing

@testable import Voice

@Suite("Whisper")
struct WhisperTests {
    private let frameSize = WhisperSegmenter.frameSize
    private func frames(_ count: Int, value: Int16 = 0) -> [Int16] {
        Array(repeating: value, count: count * frameSize)
    }

    @Test func silenceClicksAndShortPauses() throws {
        var detector = WhisperSegmenter()
        #expect(try detector.append(frames(100)).isEmpty)
        #expect(try detector.append(frames(2, value: 32000)).isEmpty)
        #expect(try detector.append(frames(40)).isEmpty)
        #expect(detector.level == 0)
        #expect(try detector.append(frames(10, value: 2900)).isEmpty)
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
        #expect(expected.count == 2)
        var segmented = WhisperSegmenter()
        var clips: [Data] = []
        for offset in stride(from: 0, to: source.count, by: 473) {
            clips += try segmented.append(source[offset..<min(source.count, offset + 473)])
        }
        #expect(clips == expected)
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
        let clips = try detector.append(samples + frames(40))
        try #require(clips.count == 1)
        let words = try await cli.transcribe(clips[0])
        #expect(words?.localizedCaseInsensitiveContains("calculator") == true)

        let longClip = WhisperSegmenter.wav(frames(1300, value: 2000))
        let task = Task { try await cli.transcribe(longClip) }
        try await Task.sleep(for: .milliseconds(20))
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
    }
}
