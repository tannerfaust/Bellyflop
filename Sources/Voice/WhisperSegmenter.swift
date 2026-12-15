import Foundation

/// A 16 kHz mono PCM16 stream. Frame counts keep endpoints independent of callback size.
struct WhisperSegmenter {
    static let rate = 16_000
    static let frameSize = rate / 50  // 20 ms
    private var frame: [Int16] = []
    private var samples: [Int16] = []
    private var noiseFloor = -50.0
    private var voiced = 0
    private var quiet = 0
    private(set) var level = 0.0

    mutating func append(_ input: some Sequence<Int16>) throws -> [Data] {
        var clips: [Data] = []
        for sample in input {
            frame.append(sample)
            guard frame.count == Self.frameSize else { continue }
            let energy = frame.reduce(0.0) { $0 + Double($1) * Double($1) }
            let power = energy / (Double(frame.count) * 32768 * 32768)
            let db = 10 * log10(max(power, 1e-10))
            level = Utterance.level(decibels: Float(db))
            samples.append(contentsOf: frame)
            frame.removeAll(keepingCapacity: true)
            if db > min(-30, max(-46, noiseFloor + 10)) {
                voiced += 1
                quiet = 0
            } else if voiced == 0 {
                noiseFloor += 0.05 * (db - noiseFloor)
                // Keep 240 ms of lead-in for quiet initial sounds.
                if samples.count > Self.frameSize * 12 { samples.removeFirst(Self.frameSize) }
            } else {
                quiet += 1
            }
            guard samples.count <= Self.rate * 28 else {
                throw VoiceError(
                    "Whisper heard 28 seconds without a pause. Try shorter requests or reduce background noise."
                )
            }
            if quiet >= 36 {
                if voiced >= 6 { clips.append(Self.wav(samples)) }
                samples.removeAll(keepingCapacity: true)
                voiced = 0
                quiet = 0
            }
        }
        return clips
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
