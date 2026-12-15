import Foundation

/// One explicitly started Google Live session. There is no reconnect, history replay, device
/// access, audio playback, or tool execution here. The caller owns consent and action policy.
public actor GeminiLive {
    public static let model = "gemini-4-live"
    static let endpoint = URL(
        string:
            "wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent"
    )!

    public enum Event: Sendable, Equatable {
        /// Raw mono signed 16-bit little-endian PCM at 24 kHz.
        case audio(Data)
        /// Transcript fragments, including any whitespace. Input can arrive out of turn order.
        case inputTranscript(String)
        /// Caption in a frame that also closes or interrupts the turn. Never release a waiting tool.
        case closingTranscript(String)
        case outputTranscript(String)
        /// Flush audio playback and discard the pending proposal.
        case interrupted
        case turnComplete
        /// Untrusted model output. Validate the action and check permission before acting.
        case proposal(id: String, actionJSON: String)
        case cancelled(ids: [String])
    }

    private enum State { case idle, starting, ready, closed }
    private let socket: URLSessionWebSocketTask
    private let setupTimeout: Duration
    private var state = State.idle
    private var receiver: Task<Void, Never>?
    private var events: AsyncThrowingStream<Event, Error>.Continuation?
    private var pending: String?
    private var seen = Set<String>()
    private var cancelled = Set<String>()

    /// No network activity until start(system:) is called.
    public init(key: String) throws {
        self.init(socket: Transport.webSocket(try Self.request(key: key)))
    }

    init(socket: URLSessionWebSocketTask, setupTimeout: Duration = .seconds(20)) {
        self.socket = socket
        self.setupTimeout = setupTimeout
        socket.maximumMessageSize = 2 * 1024 * 1024
    }

    deinit {
        receiver?.cancel()
        events?.finish()
        socket.cancel()
    }

    static func request(key: String) throws -> URLRequest {
        var request = URLRequest(url: endpoint)
        // Keep the credential out of URLs, diagnostics and model inputs.
        request.setValue(try Endpoint.validatedKey(key), forHTTPHeaderField: "x-goog-api-key")
        return request
    }

    /// Returns after the server acknowledges setup. Consume the stream promptly in its own task.
    /// Stop explicitly when sharing ends, including when leaving the stream early.
    /// Opting into proactive video allows unsolicited scene-change guidance and uses more tokens.
    public func start(system: String, proactiveVideo: Bool = false) async throws -> AsyncThrowingStream<
        Event, Error
    > {
        guard state == .idle else { throw LiveError.session }
        try Task.checkCancellation()
        let setup = try LiveWire.setup(system: system, proactiveVideo: proactiveVideo)
        state = .starting
        socket.resume()
        do {
            try await Self.handshake(socket, setup: setup, timeout: setupTimeout)
            try Task.checkCancellation()
            guard state == .starting else { throw CancellationError() }
        } catch {
            if state == .closed { throw CancellationError() }
            let safe = failure(error)
            finish(safe)
            throw safe
        }

        state = .ready
        let pair = AsyncThrowingStream<Event, Error>.makeStream(bufferingPolicy: .bufferingOldest(128))
        events = pair.continuation
        events?.onTermination = { [weak self] _ in Task { await self?.stop() } }
        receiver = Task { [weak self, socket] in
            do {
                while !Task.isCancelled {
                    let message = try await socket.receive()
                    guard let self else { return }
                    try await self.consume(message)
                }
            } catch {
                await self?.disconnected(error)
            }
        }
        return pair.stream
    }

    /// One chunk of raw mono 16 kHz little-endian PCM16. Await successive sends in order.
    public func sendPCM16(_ data: Data) async throws {
        guard !data.isEmpty, data.count.isMultiple(of: 2) else { throw LiveError.audio }
        guard data.count <= 64_000 else { throw ProviderError.tooLarge }
        try await send(LiveWire.media("audio", data: data, mime: "audio/pcm;rate=16000"))
    }

    /// Send one JPEG video frame. The caller picks which frames may leave the Mac, up to 1 fps.
    public func sendJPEG(_ data: Data) async throws {
        guard data.starts(with: [0xff, 0xd8]), data.suffix(2) == Data([0xff, 0xd9]) else {
            throw LiveError.image
        }
        guard data.count <= 5 * 1024 * 1024 else { throw ProviderError.tooLarge }
        try await send(LiveWire.media("video", data: data, mime: "image/jpeg"))
    }

    public func sendText(_ text: String) async throws {
        try await send(LiveWire.message(["realtimeInput": ["text": try LiveWire.checked(text)]]))
    }

    /// Flush the automatic voice detector when pausing the microphone. New PCM resumes input.
    public func endAudio() async throws {
        try await send(LiveWire.message(["realtimeInput": ["audioStreamEnd": true]]))
    }

    /// A result may be sent only once, for the current proposal. Drop a queued result if
    /// the user interrupted while it was waiting behind audio or a screen frame.
    public func respond(id: String, result: String) async throws {
        try Task.checkCancellation()
        guard state == .ready else { throw LiveError.session }
        if cancelled.contains(id) { return }
        guard pending == id else { throw LiveError.stale }
        let response = try LiveWire.response(id: id, result: result)
        pending = nil
        try await send(response)
    }

    public func stop() { finish(nil) }

    private func send(_ message: URLSessionWebSocketTask.Message) async throws {
        guard state == .ready else { throw LiveError.session }
        try Task.checkCancellation()
        do {
            try await socket.send(message)
            guard state == .ready else { throw CancellationError() }
        } catch {
            if state == .closed { throw CancellationError() }
            let safe = failure(error)
            finish(safe)
            throw safe
        }
    }

    private func consume(_ message: URLSessionWebSocketTask.Message) throws {
        guard state == .ready, let events else { return }
        let frame = try LiveFrame.decode(message)
        for event in try frame.events() {
            switch event {
            case .proposal(let id, _):
                guard pending == nil, seen.count < 1024, seen.insert(id).inserted else {
                    throw LiveError.proposal
                }
                pending = id
            case .cancelled(let ids):
                if let id = pending, ids.contains(id) { cancelProposal() }
            case .interrupted: cancelProposal()
            default: break
            }
            // Never silently lose a proposal cancellation or accumulate unbounded audio.
            guard case .enqueued = events.yield(event) else { throw LiveError.backlog }
        }
    }

    private func cancelProposal() {
        if let pending { cancelled.insert(pending) }
        pending = nil
    }

    private func disconnected(_ error: Error) {
        guard state == .ready else { return }
        finish(failure(error))
    }

    private func finish(_ error: Error?) {
        guard state != .closed else { return }
        let wasReady = state == .ready
        state = .closed
        pending = nil
        cancelled.removeAll()
        seen.removeAll()
        if wasReady { socket.cancel(with: .normalClosure, reason: nil) } else { socket.cancel() }
        receiver?.cancel()
        receiver = nil
        events?.finish(throwing: error)
        events = nil
    }

    /// The server's textual close reason and URLSession errors may echo private input.
    private func failure(_ error: Error) -> Error {
        if Task.isCancelled || error is CancellationError { return CancellationError() }
        if let safe = error as? LiveError { return safe }
        if let safe = error as? ProviderError { return safe }
        if let code = (socket.response as? HTTPURLResponse)?.statusCode, code >= 300 {
            return ProviderError.status(code)
        }
        if (error as? URLError)?.code == .timedOut { return ProviderError.timedOut }
        return state == .starting ? LiveError.setup : LiveError.disconnected
    }

    private static func handshake(
        _ socket: URLSessionWebSocketTask, setup: URLSessionWebSocketTask.Message, timeout: Duration
    ) async throws {
        try await withTaskCancellationHandler {
            try await withThrowingTaskGroup(of: Void.self) { group in
                group.addTask {
                    try await socket.send(setup)
                    let ack = try await LiveFrame.decode(socket.receive())
                    guard ack.setupComplete != nil else { throw LiveError.setup }
                }
                group.addTask {
                    try await Task.sleep(for: timeout)
                    throw ProviderError.timedOut
                }
                defer { group.cancelAll() }
                do { try await group.next() } catch {
                    // Wake an outstanding receive before waiting for the task group to drain.
                    socket.cancel()
                    throw error
                }
            }
        } onCancel: {
            socket.cancel()
        }
    }
}

enum LiveError: LocalizedError {
    case session, setup, disconnected, expiring, audio, image, text, stale, proposal, backlog, malformed

    var errorDescription: String? {
        switch self {
        case .session: "Start a new Gemini Live session to continue."
        case .setup: "Gemini Live couldn't start. Check your network, Google API key and model access."
        case .disconnected: "Gemini Live disconnected. Start a new session to continue."
        case .expiring: "Gemini Live reached its connection limit. Start a new session to continue."
        case .audio: "Expected a 16-bit PCM audio chunk."
        case .image: "Expected a JPEG frame."
        case .text: "Enter a message first."
        case .stale: "This proposal is no longer active."
        case .proposal: "Gemini Live returned an unexpected action. Sharing stopped."
        case .backlog: "Gemini Live stopped because responses arrived faster than they could play."
        case .malformed: "Gemini Live returned an unreadable response. Sharing stopped."
        }
    }
}
