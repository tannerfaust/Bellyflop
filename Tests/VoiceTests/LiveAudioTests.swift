import AVFoundation
import Testing

@testable import Voice

/// Core Media fixtures constructed without opening or enumerating a device.
enum AudioFixture {
    static func mono(_ values: [Int16]) throws -> CMSampleBuffer {
        let format = try #require(
            AVAudioFormat(
                commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: true))
        let frames = AVAudioFrameCount(values.count)
        let pcm = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
        pcm.frameLength = frames
        let data = try #require(pcm.int16ChannelData)
        values.withUnsafeBufferPointer { buffer in
            if let start = buffer.baseAddress { data[0].update(from: start, count: values.count) }
        }
        return try sampleBuffer(pcm)
    }

    static func device(
        rate: Int, frames: Int, channels: Int = 1, interleaved: Bool = false,
        sample: (Int, Int) -> Float
    ) throws -> CMSampleBuffer {
        let format = try #require(
            AVAudioFormat(
                commonFormat: .pcmFormatFloat32, sampleRate: Double(rate),
                channels: AVAudioChannelCount(channels), interleaved: interleaved))
        let pcm = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)))
        pcm.frameLength = AVAudioFrameCount(frames)
        let data = try #require(pcm.floatChannelData)
        for channel in 0..<channels {
            for frame in 0..<frames {
                let offset = interleaved ? frame * channels + channel : frame
                data[interleaved ? 0 : channel][offset] = sample(frame, channel)
            }
        }
        return try sampleBuffer(pcm)
    }

    private static func sampleBuffer(_ pcm: AVAudioPCMBuffer) throws -> CMSampleBuffer {
        let timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: CMTimeScale(pcm.format.sampleRate)),
            presentationTimeStamp: .zero, decodeTimeStamp: .invalid)
        let buffer = try CMSampleBuffer(
            dataBuffer: nil, formatDescription: pcm.format.formatDescription,
            numSamples: Int(pcm.frameLength), sampleTimings: [timing], sampleSizes: [])
        try buffer.setDataBuffer(fromAudioBufferList: pcm.audioBufferList)
        return buffer
    }
}

@Suite("Live audio conversion")
struct LiveAudioTests {
    @Test func exactPCMBytesAndSilenceAcrossBufferBoundaries() throws {
        var packets = LiveAudioPackets()
        let samples = (0..<960).map { Int16(truncatingIfNeeded: $0 * 101 - 32_768) }
        let prefix = try AudioFixture.mono(Array(samples.prefix(443)))
        #expect(try packets.append(prefix).isEmpty)
        let suffix = try AudioFixture.mono(Array(samples.dropFirst(443)) + Array(repeating: 0, count: 960))
        let emitted = try packets.append(suffix)
        try #require(emitted.count == 2)
        guard case .audio(let bytes, let level) = emitted[0] else {
            Issue.record("Missing PCM packet")
            return
        }
        #expect(bytes == samples.withUnsafeBytes { Data($0) })
        #expect(bytes.prefix(2) == Data([0, 0x80]))
        #expect(level > 0 && level <= 1)
        #expect(emitted[1] == .audio(Data(repeating: 0, count: 1920), 0))
    }

    @Test(arguments: [8_000, 16_000, 22_050, 24_000, 44_100, 48_000, 96_000])
    func deviceRatesPreservePitchDurationAndLevel(rate: Int) throws {
        var packets = LiveAudioPackets()
        var pcm: [Int16] = []
        for offset in stride(from: 0, to: rate, by: 473) {
            let input = try AudioFixture.device(rate: rate, frames: min(473, rate - offset)) { index, _ in
                Float(0.25 * sin(2 * .pi * 440 * Double(offset + index) / Double(rate)))
            }
            for packet in try packets.append(input) {
                guard case .audio(let bytes, let level) = packet else {
                    Issue.record("Expected an audio packet")
                    return
                }
                #expect(bytes.count == 1920)
                #expect((0.75...0.9).contains(level))
                pcm += bytes.withUnsafeBytes { bytes in
                    stride(from: 0, to: bytes.count, by: 2).map {
                        bytes.loadUnaligned(fromByteOffset: $0, as: Int16.self)
                    }
                }
            }
        }
        #expect(pcm.count == 16 * 960)
        // Exclude initial filter priming. The remaining 900 ms contain 396 cycles.
        let steady = pcm.dropFirst(960)
        let cycles = zip(steady, steady.dropFirst()).filter { $0 < 0 && $1 >= 0 }.count
        #expect((395...397).contains(cycles))
    }

    @Test(arguments: [false, true])
    func stereoRightChannelReachesWhisper(interleaved: Bool) throws {
        var converter = MicrophonePCM()
        var detector = WhisperSegmenter()
        var output: [WhisperSegmenter.Event] = []
        for chunk in 0..<60 {
            let input = try AudioFixture.device(
                rate: 48_000, frames: 960, channels: 2, interleaved: interleaved
            ) { frame, channel in
                guard channel == 1 && chunk < 17 else { return 0 }
                return Float(0.4 * sin(2 * .pi * 200 * Double(frame) / 48_000))
            }
            output += try detector.append(converter.samples(input))
        }
        try #require(output.count == 2)
        #expect(output.first == .speechBegan)
        guard case .clip(let clip) = output[1] else {
            Issue.record("Missing utterance after native stereo input")
            return
        }
        #expect(clip.prefix(4) == Data("RIFF".utf8))
    }

    @Test func changingNativeFormatsAndBoundingInput() throws {
        var packets = LiveAudioPackets()
        for rate in [48_000, 8_000, 44_100] {
            let input = try AudioFixture.device(rate: rate, frames: rate / 10) { _, _ in 0 }
            let silence = try packets.append(input)
            #expect(!silence.isEmpty)
            #expect(silence.allSatisfy { $0 == .audio(Data(repeating: 0, count: 1920), 0) })
        }
        let excessive = try AudioFixture.mono(Array(repeating: 0, count: 8_001))
        #expect(throws: VoiceError.self) { try packets.append(excessive) }
    }
}
