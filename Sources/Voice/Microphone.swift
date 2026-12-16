import AVFoundation
import Speech

/// Session setup, teardown, samples and recognition callbacks share one serial queue.
/// AVFoundation objects never cross into the controller or its main-actor event stream.
final class Microphone: VoiceSource, @unchecked Sendable {
    private let input = MicrophoneInput()
    private var queue: DispatchQueue { input.queue }
    private var pcm = MicrophonePCM()
    private var recognizer: SFSpeechRecognizer?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var recognition: SFSpeechRecognitionTask?
    private var sink: AsyncStream<VoiceEvent>.Continuation?
    private var turn = Utterance(started: 0)
    private var turnID = UUID()
    private var pending = PendingSpeechAudio()
    private var lastMeter: TimeInterval = 0
    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }
    private let whisper: WhisperCLI?
    private var segmenter = WhisperSegmenter()
    private var transcription: Task<Void, Never>?

    private let delivery: WhisperDelivery
    private let previews: Bool

    init(
        whisper: WhisperCLI? = nil, previews: Bool = true, isStopPhrase: (@Sendable (String) -> Bool)? = nil
    ) {
        delivery = WhisperDelivery(queue: input.queue, isStopPhrase: isStopPhrase)
        self.whisper = whisper
        self.previews = previews
    }

    func start(locale: Locale, sink: AsyncStream<VoiceEvent>.Continuation) {
        queue.async { [self] in
            self.sink = sink
            do {
                try open(locale)
            } catch {
                close(error.localizedDescription)
            }
        }
    }

    func stop() {
        queue.async { [self] in close() }
    }

    func resetTurn(_ id: UUID) {
        queue.async { [self] in
            guard let sink else { return }
            // Invalidate callbacks before cancelling recognition. Capture
            // continues on this queue and the next buffer starts a fresh turn.
            invalidateTurn()
            if whisper != nil {
                segmenter = WhisperSegmenter()
            } else {
                pending.removeAll()
                recognition?.cancel()
                do {
                    try nextTurn()
                } catch {
                    close(error.localizedDescription)
                    return
                }
            }
            sink.yield(.turnReset(id))
        }
    }

    private func open(_ locale: Locale) throws {
        dispatchPrecondition(condition: .onQueue(queue))
        if whisper == nil { recognizer = try VoiceAccess.offlineRecognizer(for: locale) }
        try input.start { [weak self] buffer, power in
            try self?.receive(buffer, power: power)
        } onFailure: { [weak self] message in
            self?.close(message)
        }
        if whisper == nil { try nextTurn() }
        sink?.yield(.listening(true))
    }

    private func invalidateTurn() {
        turnID = UUID()
        delivery.cancel()
        transcription?.cancel()
        transcription = nil
    }

    private func transcribe(_ wav: Data, with cli: WhisperCLI, final: Bool) {
        // A completed utterance supersedes any preview, even one whose
        // result has already been enqueued on the capture queue.
        invalidateTurn()
        let id = turnID
        transcription = Task { [weak self] in
            let event: VoiceEvent?
            do {
                let words = try await cli.transcribe(wav)
                if final {
                    event = words.map(VoiceEvent.final) ?? .discarded
                } else if let words {
                    event = .partial(words)
                } else {
                    event = nil
                }
            } catch {
                event = final ? .failure(error.localizedDescription) : nil
            }
            // Serialize completion with speech onset and stop, including cancellation races.
            self?.queue.async { [weak self] in
                guard let self, turnID == id else { return }
                transcription = nil
                if let event, let sink {
                    delivery.send(event, possibleOnset: segmenter.possibleOnset, to: sink)
                }
            }
        }
    }

    private func appendWhisper(_ buffer: CMSampleBuffer, time: TimeInterval, cli: WhisperCLI) throws {
        for event in try segmenter.append(pcm.samples(buffer)) {
            switch event {
            case .speechBegan:
                invalidateTurn()
                sink?.yield(.speechBegan)
            case .clip(let clip):
                transcribe(clip, with: cli, final: true)
            }
        }
        if !segmenter.possibleOnset { delivery.release() }
        if previews, transcription == nil, let clip = segmenter.preview() {
            transcribe(clip, with: cli, final: false)
        }
        if time - lastMeter >= 0.05 {
            lastMeter = time
            sink?.yield(.level(segmenter.level))
        }
    }

    private func nextTurn() throws {
        guard let recognizer, recognizer.supportsOnDeviceRecognition, recognizer.isAvailable else {
            throw VoiceError("On-device speech recognition is unavailable. Check Keyboard → Dictation.")
        }
        turn = Utterance(started: now)
        let id = UUID()
        turnID = id
        let next = Self.newRequest()
        request = next
        recognition = recognizer.recognitionTask(with: next) { [weak self] result, error in
            let text = result?.bestTranscription.formattedString ?? ""
            let final = result?.isFinal ?? false
            self?.queue.async { [weak self] in
                guard let self, turnID == id else { return }
                accept(text, final: final, error: error as NSError?)
            }
        }
        // Audio captured while Speech finalized the last utterance belongs to this one.
        pending.replay { next.appendAudioSampleBuffer($0) }
    }

    static func newRequest() -> SFSpeechAudioBufferRecognitionRequest {
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        request.taskHint = .dictation
        return request
    }

    private func accept(_ text: String, final: Bool, error: NSError?) {
        if let error, !final {
            // Speech can finish an idle request with "no speech detected".
            guard error.domain == "kAFAssistantErrorDomain", error.code == 1110,
                turn.partial.isEmpty, now - turn.started >= 1
            else {
                close(Self.explanation(for: error))
                return
            }
        } else {
            for event in turn.transcription(text, final: final, at: now) { sink?.yield(event) }
        }
        guard final || error != nil else { return }
        if turn.finishingSince == nil { request?.endAudio() }
        do {
            try nextTurn()
        } catch {
            close(error.localizedDescription)
        }
    }

    static func explanation(for error: NSError) -> String {
        switch (error.domain, error.code) {
        case ("kLSRErrorDomain", 102):
            "Install the selected language in System Settings → Keyboard → Dictation."
        case ("kLSRErrorDomain", 201):
            "Enable Dictation in System Settings → Keyboard for on-device speech."
        case ("kAFAssistantErrorDomain", 1700):
            "Allow Speech Recognition in System Settings → Privacy & Security."
        default:
            "Speech recognition stopped. \(error.localizedDescription)"
        }
    }

    private func receive(_ sampleBuffer: CMSampleBuffer, power: Float) throws {
        let time = now
        if let whisper {
            try appendWhisper(sampleBuffer, time: time, cli: whisper)
            return
        }
        guard let request else { return }
        if turn.finishingSince == nil {
            request.appendAudioSampleBuffer(sampleBuffer)
        } else {
            try pending.append(sampleBuffer)
        }
        guard time - lastMeter >= 0.05 else { return }
        lastMeter = time
        sink?.yield(.level(Utterance.level(decibels: power)))
        switch turn.observe(decibels: power, at: time) {
        case .listen: break
        case .finish: request.endAudio()
        case .timedOut: close("Speech recognition stopped responding. Please start listening again.")
        }
    }

    private func close(_ error: String? = nil) {
        dispatchPrecondition(condition: .onQueue(queue))
        invalidateTurn()
        pcm = MicrophonePCM()
        segmenter = WhisperSegmenter()
        if turn.finishingSince == nil { request?.endAudio() }
        recognition?.cancel()
        recognition = nil
        request = nil
        recognizer = nil
        pending.removeAll()
        turn = Utterance(started: 0)
        input.stop()
        if let error { sink?.yield(.failure(error)) }
        sink?.finish()
        sink = nil
    }
}

/// Keep both ends of the next phrase while Speech finalizes the last one.
/// Callback sizes vary. Even two seconds of 2 ms stereo Float32 buffers at 192 kHz fit.
struct PendingSpeechAudio {
    private var buffers: [CMSampleBuffer] = []
    private var byteCount = 0

    mutating func append(_ buffer: CMSampleBuffer) throws {
        let bytes = buffer.dataBuffer?.dataLength ?? buffer.totalSampleSize
        guard buffers.count < 1_024, bytes > 0, bytes <= 4 * 1_024 * 1_024 - byteCount else {
            removeAll()
            throw VoiceError("Speech couldn’t keep up. Start listening again and repeat your request.")
        }
        buffers.append(buffer)
        byteCount += bytes
    }

    mutating func replay(_ append: (CMSampleBuffer) -> Void) {
        for buffer in buffers { append(buffer) }
        removeAll()
    }

    mutating func removeAll() {
        buffers.removeAll()
        byteCount = 0
    }
}
