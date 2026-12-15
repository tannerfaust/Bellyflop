import Foundation

/// A 16 kHz mono PCM16 stream. Frame counts keep endpoints independent of callback size.
struct WhisperSegmenter {
    enum Event: Equatable {
        case speechBegan
        case clip(Data)
    }

    static let rate = 16_000
    static let frameSize = rate / 50  // 20 ms
    private var frame: [Int16] = []
    private var samples: [Int16] = []
    private var noiseFloor = -50.0
    private var recentVoice: UInt8 = 0
    private var speaking = false
    private var quiet = 0
    private var previewLength = 0
    private(set) var level = 0.0

    /// The next turn has evidence of speech but has not yet reached six voiced frames in eight.
    var possibleOnset: Bool { !speaking && recentVoice != 0 }

    mutating func append(_ input: some Sequence<Int16>) throws -> [Event] {
        var events: [Event] = []
        for sample in input {
            frame.append(sample)
            guard frame.count == Self.frameSize else { continue }
            // Remove DC offset so a constant input signal doesn't interrupt the task.
            var sum = 0.0
            var squares = 0.0
            for sample in frame {
                let value = Double(sample) / 32768
                sum += value
                squares += value * value
            }
            let mean = sum / Double(frame.count)
            let power = squares / Double(frame.count) - mean * mean
            let db = 10 * log10(max(power, 1e-10))
            level = Utterance.level(decibels: Float(db))
            let aboveFloor = db > min(-30, max(-46, noiseFloor + 10))
            let voiced = aboveFloor && Self.couldBeSpeech(frame, mean: mean)
            samples.append(contentsOf: frame)
            frame.removeAll(keepingCapacity: true)
            if !speaking {
                // Six of the last eight frames. Isolated clicks cannot add up over time.
                recentVoice = (recentVoice << 1) | (voiced ? 1 : 0)
                if !aboveFloor { noiseFloor += 0.05 * (db - noiseFloor) }
                // Keep 240 ms of lead-in plus the 160 ms onset window.
                if samples.count > Self.frameSize * 20 { samples.removeFirst(Self.frameSize) }
                if recentVoice.nonzeroBitCount >= 6 {
                    speaking = true
                    events.append(.speechBegan)
                }
            } else {
                quiet = voiced ? 0 : quiet + 1
            }
            guard samples.count <= Self.rate * 28 else {
                throw VoiceError(
                    "Whisper heard 28 seconds without a pause. Try shorter requests or reduce background noise."
                )
            }
            if quiet >= 36 {
                events.append(.clip(Self.wav(samples)))
                samples.removeAll(keepingCapacity: true)
                speaking = false
                previewLength = 0
                recentVoice = 0
                quiet = 0
            }
        }
        return events
    }

    /// Ask for a snapshot only when the decoder is free. Skip the trailing
    /// silence and slow down on longer phrases to bound repeated work.
    mutating func preview() -> Data? {
        let interval = Self.frameSize * (previewLength < Self.rate * 7 ? 70 : 140)
        guard speaking, quiet < 12, samples.count - previewLength >= interval else { return nil }
        previewLength = samples.count
        return Self.wav(samples)
    }

    /// An energy threshold alone also trips on mains hum and broadband hiss. Count
    /// crossings of the frame mean, keeping the original audio intact for Whisper.
    private static func couldBeSpeech(_ frame: [Int16], mean: Double) -> Bool {
        let midpoint = mean * 32768
        var positive = Double(frame[0]) > midpoint
        var crossings = 0
        for sample in frame.dropFirst() {
            let next = Double(sample) > midpoint
            if next != positive {
                crossings += 1
                positive = next
            }
        }
        return (3...120).contains(crossings)
    }

    static func wav(_ samples: [Int16]) -> Data {
        var file = Data("RIFF".utf8)
        func append<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.littleEndian) { file.append(contentsOf: $0) }
        }
        let byteCount = UInt32(samples.count * 2)
        append(36 + byteCount)
        file.append(contentsOf: "WAVEfmt ".utf8)
        append(UInt32(16))  // PCM format chunk size
        append(UInt16(1))  // PCM
        append(UInt16(1))  // mono
        append(UInt32(rate))
        append(UInt32(rate * 2))
        append(UInt16(2))  // block alignment
        append(UInt16(16))  // bits per sample
        file.append(contentsOf: "data".utf8)
        append(byteCount)
        // Intel and Apple silicon both use little-endian PCM samples.
        samples.withUnsafeBytes { file.append(contentsOf: $0) }
        return file
    }
}
