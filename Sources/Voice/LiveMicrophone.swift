import AVFoundation
import os

public enum LiveMicrophoneEvent: Equatable, Sendable {
    case listening(Bool)
    /// Sixty milliseconds of signed little-endian mono PCM16 at 16 kHz, plus level in 0...1.
    case audio(Data, Double)
    case failure(String)
}

/// A raw microphone stream for real-time inference. Silence travels with speech.
/// The caller explicitly starts and stops each live session. No speech recognition is used.
@MainActor
public final class LiveMicrophone {
    public var onEvent: @MainActor (LiveMicrophoneEvent) -> Void = { _ in }
    public private(set) var isListening = false
    private let source: any LiveMicrophoneSource
    private let authorize: @Sendable () async throws -> Void
    private var session: Task<Void, Never>?

    public convenience init() {
        self.init(authorize: Self.requireAccess)
    }

    convenience init(authorize: @escaping @Sendable () async throws -> Void) {
        self.init(source: LiveCapture(), authorize: authorize)
    }

    /// Never ask macOS for access from an executable without a usage description.
    public nonisolated static func requireAccess() async throws {
        try Task.checkCancellation()
        if AVCaptureDevice.authorizationStatus(for: .audio) == .authorized { return }
        try await VoiceAccess.microphone()
    }

    init(source: any LiveMicrophoneSource, authorize: @escaping @Sendable () async throws -> Void) {
        self.source = source
        self.authorize = authorize
    }

    public func start() {
        guard session == nil else { return }
        session = Task { [weak self, source, authorize] in
            do {
                try Task.checkCancellation()
                try await authorize()
            } catch {
                if !Task.isCancelled { self?.fail(error.localizedDescription) }
                return
            }
            guard !Task.isCancelled else { return }
            // Prefer fresh audio if the main actor is busy. Bound backlog to 240 ms.
            let (events, sink) = AsyncStream.makeStream(
                of: LiveMicrophoneEvent.self, bufferingPolicy: .bufferingNewest(4))
            source.start(sink: sink)
            for await event in events {
                guard let self, !Task.isCancelled else { return }
                switch event {
                case .failure(let message):
                    fail(message)
                    return
                case .listening(false):
                    stop()
                    return
                case .listening(true), .audio:
                    // An initial burst can displace the state event in the bounded stream.
                    if !isListening {
                        isListening = true
                        onEvent(.listening(true))
                    }
                    if case .audio = event, !Task.isCancelled { onEvent(event) }
                }
            }
            if !Task.isCancelled { self?.fail("The microphone stream ended. Start listening again.") }
        }
    }

    /// Invalidate queued audio synchronously. Device teardown runs on the capture queue.
    public func stop() {
        guard let session else { return }
        session.cancel()
        self.session = nil
        source.stop()
        isListening = false
        onEvent(.listening(false))
    }

    private func fail(_ message: String) {
        stop()
        onEvent(.failure(message))
    }

    deinit {
        session?.cancel()
        source.stop()
    }
}

protocol LiveMicrophoneSource: Sendable {
    func start(sink: AsyncStream<LiveMicrophoneEvent>.Continuation)
    func stop()
}

/// Only the cancellation token crosses queues. All device and converter state
/// lives on the input's serial queue, including the incomplete packet.
private final class LiveCapture: LiveMicrophoneSource, @unchecked Sendable {
    private let input = MicrophoneInput()
    private let generation = OSAllocatedUnfairLock(initialState: UUID())
    private var sink: AsyncStream<LiveMicrophoneEvent>.Continuation?
    private var audio = LiveAudioPackets()

    func start(sink: AsyncStream<LiveMicrophoneEvent>.Continuation) {
        let token = generation.withLock { $0 }
        input.queue.async { [self] in
            guard generation.withLock({ $0 == token }) else {
                sink.finish()
                return
            }
            self.sink = sink
            do {
                try input.start { [weak self] buffer, _ in
                    guard let self else { return }
                    for packet in try audio.append(buffer) { sink.yield(packet) }
                } onFailure: { [weak self] message in
                    self?.close(message)
                }
                sink.yield(.listening(true))
            } catch {
                close(error.localizedDescription)
            }
        }
    }

    func stop() {
        generation.withLock { $0 = UUID() }
        input.queue.async { [self] in close() }
    }

    private func close(_ message: String? = nil) {
        dispatchPrecondition(condition: .onQueue(input.queue))
        input.stop()
        audio = LiveAudioPackets()
        if let message { sink?.yield(.failure(message)) }
        sink?.finish()
        sink = nil
    }
}

struct LiveAudioPackets {
    private static let samplesPerPacket = MicrophonePCM.rate * 60 / 1000
    private var pcm = MicrophonePCM()
    private var pending: [Int16] = []
    private var energy = 0.0

    mutating func append(_ buffer: CMSampleBuffer) throws -> [LiveMicrophoneEvent] {
        var packets: [LiveMicrophoneEvent] = []
        for sample in try pcm.samples(buffer) {
            pending.append(sample.littleEndian)
            let value = Double(sample) / 32768
            energy += value * value
            if pending.count == Self.samplesPerPacket {
                let db = 10 * log10(max(energy / Double(pending.count), 1e-10))
                let data = pending.withUnsafeBytes { Data($0) }
                packets.append(.audio(data, Utterance.level(decibels: Float(db))))
                pending.removeAll(keepingCapacity: true)
                energy = 0
            }
        }
        return packets
    }
}
