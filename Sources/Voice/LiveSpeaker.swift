import AVFoundation

/// Plays one stream of 24 kHz signed little-endian mono PCM16 or a local spoken reply.
/// Constructing a speaker does not open an output device.
@MainActor
public final class LiveSpeaker {
    private static let rate = 24_000
    private let output: any LiveSpeakerOutput
    private let frameLimit: Int
    private var pending: [UUID: Int] = [:]
    private var queuedFrames = 0

    public var isPlaying: Bool { queuedFrames > 0 || output.isSpeaking }

    /// The backlog limit is clamped to 0.1...30 seconds. At most 256 chunks are scheduled.
    public convenience init(maxBufferedSeconds: Double = 6) {
        self.init(output: SystemSpeaker(), maxBufferedSeconds: maxBufferedSeconds)
    }

    convenience init(language: String) {
        self.init(output: SystemSpeaker(language: language))
    }

    init(output: any LiveSpeakerOutput, maxBufferedSeconds: Double = 6) {
        self.output = output
        let seconds = maxBufferedSeconds.isFinite ? min(30, max(0.1, maxBufferedSeconds)) : 6
        frameLimit = Int(seconds * Double(Self.rate))
    }

    /// Reject oversized or malformed input before allocating or opening the audio engine.
    public func play(_ pcm: Data) throws {
        guard !pcm.isEmpty, pcm.count.isMultiple(of: 2) else {
            throw VoiceError("Expected complete PCM16 audio samples.")
        }
        let frames = pcm.count / 2
        guard frames <= frameLimit - queuedFrames, pending.count < 256 else {
            throw VoiceError("Live audio playback fell behind. Pause and resume the session.")
        }
        guard let format = AVAudioFormat(standardFormatWithSampleRate: Double(Self.rate), channels: 1),
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)),
            let samples = buffer.floatChannelData?[0]
        else { throw VoiceError("Couldn’t prepare audio playback.") }
        buffer.frameLength = AVAudioFrameCount(frames)
        pcm.withUnsafeBytes { bytes in
            for frame in 0..<frames {
                let sample = bytes.loadUnaligned(fromByteOffset: frame * 2, as: Int16.self)
                samples[frame] = Float(Int16(littleEndian: sample)) / 32768
            }
        }
        if output.isSpeaking { stop() }
        let id = UUID()
        pending[id] = frames
        queuedFrames += frames
        do {
            try output.enqueue(buffer) { [weak self] in
                // A late callback from an interrupted turn cannot consume a new turn's budget.
                guard let self, let count = pending.removeValue(forKey: id) else { return }
                queuedFrames -= count
                if queuedFrames == 0 { output.pause() }
            }
        } catch {
            stop()
            throw error
        }
    }

    /// Replace the previous reply. Local synthesis never queues multiple utterances.
    public func speak(_ text: String) {
        stop()
        let message = String(text.prefix(2_000)).trimmingCharacters(in: .whitespacesAndNewlines)
        if !message.isEmpty { output.speak(message) }
    }

    /// Interrupt playback, release the engine and forget pending completions.
    public func stop() {
        pending.removeAll()
        queuedFrames = 0
        output.stop()
    }

    deinit {
        Task { @MainActor [output] in output.stop() }
    }
}

@MainActor
protocol LiveSpeakerOutput: AnyObject, Sendable {
    var isSpeaking: Bool { get }
    func enqueue(_ buffer: AVAudioPCMBuffer, played: @escaping @MainActor @Sendable () -> Void) throws
    func speak(_ text: String)
    func pause()
    func stop()
}

@MainActor
private final class SystemSpeaker: LiveSpeakerOutput {
    private let language: String?
    private var graph: (engine: AVAudioEngine, node: AVAudioPlayerNode)?
    private var synthesizer: AVSpeechSynthesizer?
    var isSpeaking: Bool { synthesizer?.isSpeaking == true }

    init(language: String? = nil) {
        self.language = language
    }

    func enqueue(_ buffer: AVAudioPCMBuffer, played: @escaping @MainActor @Sendable () -> Void) throws {
        if graph == nil {
            let engine = AVAudioEngine()
            let hardware = engine.outputNode.outputFormat(forBus: 0)
            guard hardware.sampleRate > 0, hardware.channelCount > 0 else {
                throw VoiceError("Choose an audio output in System Settings → Sound.")
            }
            let node = AVAudioPlayerNode()
            engine.attach(node)
            engine.connect(node, to: engine.mainMixerNode, format: buffer.format)
            graph = (engine, node)
        }
        guard let (engine, node) = graph else { throw VoiceError("Couldn’t start audio playback.") }
        if !engine.isRunning { try engine.start() }
        node.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { @Sendable _ in
            Task { @MainActor in played() }
        }
        if !node.isPlaying { node.play() }
    }

    func speak(_ text: String) {
        let speech = AVSpeechSynthesizer()
        synthesizer = speech
        let utterance = AVSpeechUtterance(string: text)
        if let language { utterance.voice = AVSpeechSynthesisVoice(language: language) }
        speech.speak(utterance)
    }

    func pause() {
        graph?.engine.pause()
    }

    func stop() {
        synthesizer?.stopSpeaking(at: .immediate)
        synthesizer = nil
        graph?.node.stop()
        graph?.engine.stop()
        graph = nil
    }
}
