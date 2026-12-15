import AppKit
import Desktop
import Observation
import Providers
import Voice

import enum Flight.Action
import enum Flight.Command
import enum Flight.FlightError
import enum Flight.Planner
import struct Flight.VoiceTarget

/// One consent, one foreground process and one display. Never reused on restart.
@MainActor @Observable final class LiveSession {
    let target: VoiceTarget
    let engine: LiveEngine
    private let prefs: Preferences
    private let mic: LiveMicrophone
    private let screen = LiveScreenSource()
    private let speaker = LiveSpeaker()
    private let model = LocalLive()
    private(set) var status = "Starting…"
    private(set) var heard = ""
    private(set) var reply = ""
    private(set) var level = 0.0
    private(set) var listening = false
    private(set) var muted = false
    private(set) var speechSuppressed = false
    private var resuming = false
    var acceptsVoice: Bool { listening && !muted && !resuming && !speechSuppressed }
    var displayStatus: String {
        guard listening else { return status }
        if muted { return "Mic off · Screen on" }
        if resuming { return "Starting mic · Screen on" }
        if speechSuppressed { return "Voice paused · Screen on" }
        return working ? "Thinking…" : status
    }
    private(set) var working = false
    private(set) var frames = 0
    private(set) var previewCount = 0
    private(set) var finalCount = 0
    @ObservationIgnored private(set) var lastFinalWasAnswer = false
    private(set) var elapsed = 0
    private(set) var stopped = false
    var playReplies: Bool
    @ObservationIgnored var onEnd: (String) -> Void = { _ in }
    @ObservationIgnored var onInterrupt: () -> Void = {}
    @ObservationIgnored var onStep: (Action, String, Data) -> Void = { _, _, _ in }
    @ObservationIgnored private var jobs: [Task<Void, Never>] = []
    @ObservationIgnored private var local: LocalStream?
    @ObservationIgnored private var showingPreview = false
    @ObservationIgnored private var cloud: GeminiLive?
    @ObservationIgnored private var sender: AsyncStream<Packet>.Continuation?
    @ObservationIgnored private var current: Data?
    @ObservationIgnored private var pending: String?
    @ObservationIgnored private var proposalCount = 0
    @ObservationIgnored private var sentJPEG: Data?
    @ObservationIgnored private var proposalWait: Task<Void, Never>?
    @ObservationIgnored private var request = LiveRequest()
    @ObservationIgnored private var newReply = true
    @ObservationIgnored private var voiceCooldown: ContinuousClock.Instant?
    @ObservationIgnored private var captureStarted: ContinuousClock.Instant?
    @ObservationIgnored private var lastPacket: ContinuousClock.Instant?
    @ObservationIgnored private var lastFrame: ContinuousClock.Instant?
    @ObservationIgnored private var began: ContinuousClock.Instant?

    enum Packet: Sendable {
        case audio(Data)
        case frame(Data)
        case text(String)
        case result(String, String)
        case endAudio
    }

    init(
        target: VoiceTarget, prefs: Preferences, startMuted: Bool = false,
        microphone: LiveMicrophone = LiveMicrophone()
    ) {
        mic = microphone
        self.target = target
        self.prefs = prefs
        self.engine = prefs.liveEngine
        muted = startMuted
        playReplies = prefs.liveAudioReplies
        mic.onEvent = { [weak self] event in self?.handle(event) }
    }

    /// UI previews and synthetic tests. Construction starts no device or server.
    static func sample(
        muted: Bool = false, working: Bool = false, playback: Bool = false,
        microphone: LiveMicrophone = LiveMicrophone(), localStream: LocalStream? = nil
    ) -> LiveSession {
        var prefs = Preferences()
        prefs.liveEngine = .local
        let session = LiveSession(
            target: VoiceTarget(pid: 0, displayID: 0), prefs: prefs, microphone: microphone)
        session.status = "Listening"
        session.listening = true
        session.elapsed = 26
        session.frames = 5
        session.muted = muted
        session.working = working
        session.playReplies = playback
        if playback { session.updatePlaybackGate(playing: true, at: .now) }
        session.level = session.acceptsVoice ? 0.61 : 0
        session.heard = "What changed on the button?"
        session.reply = "It turned red. The number changed from 61 to 83."
        if let localStream { session.bindLocal(localStream) }
        return session
    }

    func start() {
        guard !stopped, jobs.isEmpty else { return }
        screen.onInvalidated = { [weak self] issue in self?.end(issue) }
        run { [self] in
            guard CGPreflightScreenCaptureAccess() else {
                throw FlightError.message("Allow Screen Recording in Access, then reopen Bellyflop.")
            }
            if !muted {
                status = "Checking microphone…"
                try await LiveMicrophone.requireAccess()
            }
            try Task.checkCancellation()
            guard target == MacDesktop.voiceTarget() else {
                throw FlightError.message("The target changed. Bring the app forward and start again.")
            }
            if engine == .local {
                status = "Loading Gemma…"
                try await model.start()
                try Task.checkCancellation()
                startLocal()
            }
            try Task.checkCancellation()
            guard !stopped else { return }
            status = "Connecting screen…"
            try await screen.start(on: target)
            try Task.checkCancellation()
            for _ in 0..<30 {
                if try await capture() { break }
                try await Task.sleep(for: .milliseconds(120))
            }
            try Task.checkCancellation()
            guard !stopped, current != nil else {
                throw FlightError.message("No screen frames. Check Screen Recording in Access.")
            }
            if !muted {
                status = "Starting microphone…"
                mic.start()
                for _ in 0..<80 {
                    if lastPacket != nil { break }
                    try await Task.sleep(for: .milliseconds(100))
                }
                try Task.checkCancellation()
                guard lastPacket != nil, !stopped else {
                    throw FlightError.message("The microphone didn’t start. Check your input device.")
                }
            }
            if engine == .google {
                status = "Connecting to Google…"
                try await startCloud()
                try Task.checkCancellation()
                if let frame = try await screen.latest() { current = frame }
                guard !stopped, let current, target == MacDesktop.voiceTarget() else {
                    throw FlightError.message("Live stopped when the target changed.")
                }
                send(.frame(current))
                lastFrame = .now
            }
            guard !stopped else { return }
            began = .now
            listening = true
            status = muted ? "Mic off · Screen on" : "Listening"
            try await poll()
        }
    }

    private func run(_ work: @escaping @MainActor () async throws -> Void) {
        jobs.append(
            Task { [weak self] in
                do { try await work() } catch { if !Task.isCancelled { self?.end(error.localizedDescription) } }
            })
    }

    private func poll() async throws {
        guard let began else { return }
        let limit = engine == .google ? 540 : 1800
        while !stopped {
            try await Task.sleep(for: .milliseconds(240))
            try Task.checkCancellation()
            guard target == MacDesktop.voiceTarget() else {
                throw FlightError.message("Live stopped when the app or display changed.")
            }
            let now = ContinuousClock.now
            elapsed = Int(began.duration(to: now).components.seconds)
            if elapsed >= limit {
                end("Live session ended. Start again to continue.")
                return
            }
            if microphoneStalled(at: now) {
                throw FlightError.message("The microphone stopped sending audio. Check the input device.")
            }
            let cadence: Duration = engine == .local ? .milliseconds(400) : .seconds(1)
            if lastFrame.map({ $0.duration(to: now) >= cadence }) ?? true { _ = try await capture() }
            if listening && prefs.liveWatch && !speaker.isPlaying { local?.noticeChanges(at: now) }
        }
    }

    private func capture() async throws -> Bool {
        lastFrame = .now
        guard let jpeg = try await screen.latest(), !stopped else { return false }
        try Task.checkCancellation()
        frames += 1
        current = jpeg
        if engine == .google {
            if listening { send(.frame(jpeg)) }
        } else {
            local?.frame(jpeg)
        }
        return true
    }

    func submit(_ text: String) {
        guard !stopped, listening, !text.isEmpty, text.utf8.count <= 8000 else { return }
        speaker.stop()
        if let local {
            local.type(text)
            heard = text
        } else {
            withdraw("User redirected the session.")
            guard !stopped else { return }
            reply = ""
            heard = text
            request.enqueue(text)
            working = true
            send(.text(text))
        }
    }

    func microphoneStalled(at now: ContinuousClock.Instant) -> Bool {
        guard listening, !muted, let lastSignal = lastPacket ?? captureStarted else { return false }
        return lastSignal.duration(to: now) > .seconds(4)
    }

    func toggleMicrophone() {
        guard listening, !stopped else { return }
        if muted {
            muted = false
            resuming = true
            captureStarted = nil
            lastPacket = nil
            status = "Resuming…"
            mic.start()
        } else {
            muted = true
            resuming = false
            speechSuppressed = false
            mic.stop()
            level = 0
            local?.discardSpeech()
            // A preview can still be visible while its final is already running.
            clearPartial()
            if engine == .google { send(.endAudio) }
            status = "Mic off · Screen on"
        }
    }

    func togglePlayback() {
        playReplies.toggle()
        if !playReplies { speaker.stop() }
    }

    /// Update from the same packets we actually silence. A pause in recognition
    /// leaves display sharing, typing and the Stop button active.
    func updatePlaybackGate(playing: Bool, at now: ContinuousClock.Instant) {
        if playing { voiceCooldown = now + .milliseconds(260) }
        let paused = voiceCooldown.map { $0 > now } ?? false
        if paused != speechSuppressed { speechSuppressed = paused }
    }

    private func handle(_ event: LiveMicrophoneEvent) {
        guard !stopped else { return }
        switch event {
        case .failure(let issue): end(issue)
        case .listening(let on):
            // The device starts after permission is granted. Until its first
            // packet arrives we still cannot accept spoken corrections.
            if on && !muted { captureStarted = .now }
            if !on && listening && !muted {
                // A capture failure sends its specific error immediately after this event.
                Task { [weak self] in
                    guard let self, !stopped, !muted, !mic.isListening else { return }
                    end("The microphone disconnected.")
                }
            }
        case .audio(let pcm, let value):
            lastPacket = .now
            guard listening, !muted else { return }
            if resuming {
                resuming = false
                status = "Listening"
            }
            // Prevent the assistant from speaking commands to itself. Keep the
            // remote clock moving with silence even during speaker playback.
            updatePlaybackGate(playing: speaker.isPlaying, at: .now)
            level = speechSuppressed ? 0 : value
            let bytes = speechSuppressed ? Data(count: pcm.count) : pcm
            if engine == .local { local?.append(bytes, level: level) } else { send(.audio(bytes)) }
        }
    }

    private func startLocal() {
        let stream = LocalStream { [model, prefs] window, history in
            try await model.infer(
                window, guide: prefs.mode == .guide, instructions: prefs.instructions, history: history)
        }
        bindLocal(stream)
    }

    private func clearPartial() {
        guard showingPreview else { return }
        showingPreview = false
        heard = ""
        reply = ""
    }

    private func bindLocal(_ stream: LocalStream) {
        local = stream
        stream.onWorking = { [weak self] in self?.working = $0 }
        stream.onSpeech = { [weak self] in
            guard let self, !stopped else { return }
            if pending == nil { onInterrupt() } else { withdraw("New speech.") }
            showingPreview = false
            heard = ""
            reply = ""
        }
        stream.onError = { [weak self] error in
            self?.clearPartial()
            self?.reply = error
        }
        stream.onResult = { [weak self] window, result in
            guard let self, !stopped else { return }
            showingPreview = window.stage == .preview
            if window.stage == .change {
                guard prefs.liveWatch, case .answer(let text) = result.action else { return }
                heard = ""
                reply = text
                if playReplies { speaker.speak(text) }
                return
            }
            heard = String(result.heard.suffix(1200))
            if Self.stopPhrase(heard) {
                end("")
                return
            }
            // Partial speech updates the panel but cannot authorize or execute a step.
            if window.stage == .preview {
                previewCount += 1
                if case .answer(let text) = result.action { reply = text }
                return
            }
            finalCount += 1
            lastFinalWasAnswer = result.isAnswer
            switch result.action {
            case .answer(let text), .ask(let text):
                reply = text
                if playReplies { speaker.speak(text) }
            case .none: reply = ""
            case .some(let action):
                reply = ""
                propose(action, id: "local", heard: result.heard, jpeg: window.jpeg)
            }
        }
    }

    private func startCloud() async throws {
        guard let key = try GeminiLiveKeychain.read() else {
            throw FlightError.message("Add a Gemini API key in Live first.")
        }
        let connection = try GeminiLive(key: key)
        cloud = connection
        let events = try await connection.start(
            system: LivePrompt.gemini(guide: prefs.mode == .guide, instructions: prefs.instructions),
            proactiveVideo: prefs.liveWatch)
        try Task.checkCancellation()
        let (packets, sink) = AsyncStream.makeStream(of: Packet.self, bufferingPolicy: .bufferingOldest(14))
        sender = sink
        run { [weak self] in
            for await packet in packets {
                try Task.checkCancellation()
                guard let self, !stopped, target == MacDesktop.voiceTarget() else {
                    throw FlightError.message("Live stopped when the target changed.")
                }
                switch packet {
                case .audio(let data): try await connection.sendPCM16(data)
                case .endAudio: try await connection.endAudio()
                case .frame(let data):
                    try await connection.sendJPEG(data)
                    if !stopped { sentJPEG = data }
                case .text(let value):
                    try await connection.sendText(value)
                    if !stopped { request.sent() }
                case .result(let id, let result): try await connection.respond(id: id, result: result)
                }
            }
        }
        run { [weak self] in
            for try await event in events {
                try Task.checkCancellation()
                guard let self, !stopped else { return }
                try receive(event)
            }
            self?.end("Gemini Live disconnected. Start again to reconnect.")
        }
    }

    private func send(_ packet: Packet) {
        guard !stopped else { return }
        guard let sender, case .enqueued = sender.yield(packet) else {
            end("Live stopped because Google couldn’t keep up with the stream.")
            return
        }
    }

    private func receive(_ event: GeminiLive.Event) throws {
        switch event {
        case .audio(let data):
            if playReplies && !request.sendingText { try speaker.play(data) }
        case .closingTranscript(let fragment):
            // Do not let an async waiter pick this up before the boundary event.
            withdraw("The spoken request changed. Check the new instruction.")
            guard !stopped else { return }
            let caption = request.caption(adding: fragment)
            if request.canShowSpeech { heard = caption }
            if Self.stopPhrase(caption) { end("") }
        case .inputTranscript(let fragment):
            if pending != nil { withdraw("The spoken request changed. Check the new instruction.") }
            guard !stopped else { return }
            if request.evidence == .awaitingTranscript { reply = "" }
            let caption = request.appendSpeech(fragment)
            if request.canShowSpeech { heard = caption }
            if Self.stopPhrase(caption) { end("") }
        case .outputTranscript(let fragment):
            guard !request.sendingText else { return }
            reply = String(((newReply ? "" : reply) + fragment).suffix(4000))
            newReply = false
            working = false
        case .turnComplete:
            if let id = request.finishTurn() {
                cancelWait()
                send(.result(id, "The turn ended before review. Ask for clarification."))
            }
            newReply = true
            working = request.sendingText
        case .interrupted:
            speaker.stop()
            cancelWait()
            pending = nil
            reply = ""
            _ = request.finishTurn(interrupted: true)
            newReply = true
            working = request.sendingText
            onInterrupt()
        case .cancelled(let ids):
            if let id = request.waitingID, ids.contains(id) { cancelWait() }
            if let pending, ids.contains(pending) {
                self.pending = nil
                onInterrupt()
            }
        case .proposal(let id, let raw):
            guard let jpeg = sentJPEG, pending == nil, let action = try? Planner.decode(raw),
                request.beginWait(id)
            else {
                send(.result(id, "Cannot perform this step. Ask the user to repeat the request."))
                return
            }
            // Transcription and tool events can arrive out of order. Freeze
            // the last successfully sent image, never a newer queued one.
            proposalWait = Task { [weak self] in
                for _ in 0..<15 {
                    if self?.request.evidence != .awaitingTranscript { break }
                    do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
                }
                guard let self, !stopped, request.waitingID == id, !Task.isCancelled else { return }
                request.clearWait()
                proposalWait = nil
                guard case .goal(let goal) = request.evidence else {
                    send(.result(id, "Missing or ambiguous user request. Ask for clarification."))
                    return
                }
                propose(action, id: id, heard: goal, jpeg: jpeg)
            }
        }
    }

    nonisolated static func stopPhrase(_ text: String) -> Bool {
        let phrase = text.lowercased().trimmingCharacters(
            in: .whitespacesAndNewlines.union(.punctuationCharacters))
        return phrase == "stop live" || Command.isStopPhrase(phrase)
    }

    private func propose(_ action: Action, id: String, heard: String, jpeg: Data) {
        guard !stopped, target == MacDesktop.voiceTarget() else {
            end("Live target changed.")
            return
        }
        guard proposalCount < max(1, min(prefs.maxSteps, 40)) else {
            end("Live step limit reached. Start again to continue.")
            return
        }
        proposalCount += 1
        pending = id
        onStep(action, heard, jpeg)
    }

    private func cancelWait() {
        proposalWait?.cancel()
        proposalWait = nil
        request.clearWait()
    }

    private func withdraw(_ reason: String) {
        if let waitingID = request.waitingID {
            cancelWait()
            send(.result(waitingID, reason))
        }
        if pending != nil {
            finishStep(reason)
            onInterrupt()
        }
    }

    func finishStep(_ result: String) {
        guard let id = pending, !stopped else { return }
        pending = nil
        if engine == .google { send(.result(id, result)) }
    }

    func end(_ reason: String = "") {
        guard !stopped else { return }
        stopped = true
        for job in jobs { job.cancel() }
        jobs.removeAll()
        sender?.finish()
        sender = nil
        mic.stop()
        screen.stop()
        speaker.stop()
        local?.stop()
        local = nil
        model.stop()
        if let cloud { Task { await cloud.stop() } }
        cloud = nil
        cancelWait()
        current = nil
        sentJPEG = nil
        pending = nil
        request = LiveRequest()
        listening = false
        speechSuppressed = false
        voiceCooldown = nil
        onEnd(reason)
    }
}
