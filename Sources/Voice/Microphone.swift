import AVFoundation
import Speech

/// Session setup, teardown, samples and recognition callbacks share one serial queue.
/// AVFoundation objects never cross into the controller or its main-actor event stream.
final class Microphone: NSObject, VoiceSource, AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable
{
    private let queue = DispatchQueue(label: "Bellyflop.Voice", qos: .userInitiated)
    private var capture: AVCaptureSession?
    private var output: AVCaptureAudioDataOutput?
    private var recognizer: SFSpeechRecognizer?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var recognition: SFSpeechRecognitionTask?
    private var sink: AsyncStream<VoiceEvent>.Continuation?
    private var turn = Utterance(started: 0)
    private var turnID = UUID()
    private var pending: [CMSampleBuffer] = []
    private var lastSample: TimeInterval = 0
    private var lastMeter: TimeInterval = 0
    private var watchdog: DispatchSourceTimer?
    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }
    private let whisper: WhisperCLI?
    private var segmenter = WhisperSegmenter()
    private var transcription: Task<Void, Never>?

    private let previews: Bool

    init(whisper: WhisperCLI? = nil, previews: Bool = true) {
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
            turnID = UUID()
            if whisper != nil {
                transcription?.cancel()
                transcription = nil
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
        guard let device = AVCaptureDevice.default(for: .audio), device.isConnected else {
            throw VoiceError("Connect a microphone and choose it in System Settings → Sound → Input.")
        }
        let session = AVCaptureSession()
        let input = try AVCaptureDeviceInput(device: device)
        guard session.canAddInput(input) else { throw VoiceError("The selected microphone is unavailable.") }
        session.addInput(input)
        let audio = AVCaptureAudioDataOutput()
        if whisper != nil {
            audio.audioSettings = [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: Double(WhisperSegmenter.rate),
                AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false,
            ]
        }
        guard session.canAddOutput(audio) else { throw VoiceError("This microphone cannot supply audio.") }
        session.addOutput(audio)
        capture = session
        output = audio
        audio.setSampleBufferDelegate(self, queue: queue)
        session.startRunning()
        guard session.isRunning else { throw VoiceError("Couldn’t start the microphone. Check Sound → Input.") }
        if whisper == nil { try nextTurn() }
        lastSample = now
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 1, repeating: 1)
        timer.setEventHandler { [weak self] in
            guard let self, now - lastSample > 3 else { return }
            close("Microphone input stopped. Check the device, then start listening again.")
        }
        watchdog = timer
        timer.resume()
        sink?.yield(.listening(true))
    }

    private func transcribe(_ wav: Data, with cli: WhisperCLI, final: Bool) {
        // A completed utterance supersedes any preview, even one whose
        // result has already been enqueued on the capture queue.
        transcription?.cancel()
        turnID = UUID()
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
                if let event { sink?.yield(event) }
            }
        }
    }

    private func appendWhisper(_ buffer: CMSampleBuffer, time: TimeInterval, cli: WhisperCLI) throws {
        let unsupported = VoiceError("The microphone did not deliver 16 kHz mono PCM. Choose another input.")
        guard let format = buffer.formatDescription?.audioStreamBasicDescription,
            format.mFormatID == kAudioFormatLinearPCM, format.mBitsPerChannel == 16,
            format.mSampleRate == Double(WhisperSegmenter.rate), format.mChannelsPerFrame == 1,
            format.mFormatFlags & kAudioFormatFlagIsSignedInteger != 0,
            format.mFormatFlags & kAudioFormatFlagIsBigEndian == 0
        else { throw unsupported }
        try buffer.withAudioBufferList { buffers, _ in
            guard buffers.count == 1, let data = buffers[0].mData else { throw unsupported }
            let pcm = UnsafeBufferPointer(
                start: data.assumingMemoryBound(to: Int16.self),
                count: Int(buffers[0].mDataByteSize) / 2)
            for event in try segmenter.append(pcm) {
                switch event {
                case .speechBegan:
                    turnID = UUID()
                    transcription?.cancel()
                    transcription = nil
                    sink?.yield(.speechBegan)
                case .clip(let clip):
                    transcribe(clip, with: cli, final: true)
                }
            }
        }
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
        for buffer in pending { next.appendAudioSampleBuffer(buffer) }
        pending.removeAll(keepingCapacity: true)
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

    func captureOutput(
        _ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        dispatchPrecondition(condition: .onQueue(queue))
        guard output === self.output, sampleBuffer.isValid else { return }
        let time = now
        lastSample = time
        if let whisper {
            do { try appendWhisper(sampleBuffer, time: time, cli: whisper) } catch {
                close(error.localizedDescription)
            }
            return
        }
        guard let request else { return }
        if turn.finishingSince == nil {
            request.appendAudioSampleBuffer(sampleBuffer)
        } else if pending.count < 160 {
            pending.append(sampleBuffer)
        }
        guard time - lastMeter >= 0.05 else { return }
        lastMeter = time
        let power = connection.audioChannels.first?.averagePowerLevel ?? -80
        sink?.yield(.level(Utterance.level(decibels: power)))
        switch turn.observe(decibels: power, at: time) {
        case .listen: break
        case .finish: request.endAudio()
        case .timedOut: close("Speech recognition stopped responding. Please start listening again.")
        }
    }

    private func close(_ error: String? = nil) {
        dispatchPrecondition(condition: .onQueue(queue))
        turnID = UUID()
        watchdog?.cancel()
        watchdog = nil
        transcription?.cancel()
        transcription = nil
        segmenter = WhisperSegmenter()
        if turn.finishingSince == nil { request?.endAudio() }
        recognition?.cancel()
        recognition = nil
        request = nil
        recognizer = nil
        pending.removeAll()
        turn = Utterance(started: 0)
        output?.setSampleBufferDelegate(nil, queue: nil)
        output = nil
        capture?.stopRunning()
        capture = nil
        if let error { sink?.yield(.failure(error)) }
        sink?.finish()
        sink = nil
    }
}
