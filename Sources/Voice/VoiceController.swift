import AVFoundation
import Speech

public enum VoiceEvent: Sendable, Equatable {
    case listening(Bool)
    /// Sent once when speech starts. Use this to pause work, never to authorize an action.
    case speechBegan
    /// Speech ended without recognizable words. Discard any partials and samples.
    case discarded
    /// Earlier queued hypotheses precede this marker on the same stream.
    case turnReset(UUID)
    /// Replaces the current hypothesis. The recognizer may still revise these words.
    case partial(String)
    /// One completed utterance. Listening continues until stopped or interrupted.
    case final(String)
    /// Microphone power scaled to 0...1.
    case level(Double)
    case failure(String)
}

@MainActor
public final class VoiceController {
    public var onEvent: @MainActor (VoiceEvent) -> Void = { _ in }
    public private(set) var isListening = false
    public var isStarting: Bool { session != nil && !isListening }

    /// A snapshot of installed on-device locales. Refresh after installing a language.
    public static var supportedLocales: [Locale] {
        SFSpeechRecognizer.supportedLocales()
            .filter { SFSpeechRecognizer(locale: $0)?.supportsOnDeviceRecognition == true }
            .sorted { $0.identifier < $1.identifier }
    }

    private let source: any VoiceSource
    private let authorize: @Sendable (Locale) async throws -> Void
    private var activeSource: (any VoiceSource)?
    private var session: Task<Void, Never>?

    public convenience init() {
        self.init(source: Microphone(), authorize: VoiceAccess.request)
    }

    init(source: any VoiceSource, authorize: @escaping @Sendable (Locale) async throws -> Void) {
        self.source = source
        self.authorize = authorize
    }

    /// Idempotent while waiting for permission or listening. Stop before switching languages.
    public func start(locale: Locale = .current) {
        begin(source: source, locale: locale, authorize: authorize)
    }

    /// Whisper submits each complete utterance after a pause. Only microphone access is needed.
    /// Supply the host's Stop predicate to let a new utterance interrupt a pending command.
    public func startWhisper(
        executable: URL, model: URL, language: String = "auto", previews: Bool = true,
        isStopPhrase: (@Sendable (String) -> Bool)? = nil
    ) {
        let cli = WhisperCLI(executable: executable, model: model, language: language)
        let source = Microphone(whisper: cli, previews: previews, isStopPhrase: isStopPhrase)
        begin(source: source, locale: .current) { _ in
            try cli.validate()
            try await VoiceAccess.microphone()
        }
    }

    private func begin(
        source: any VoiceSource, locale: Locale,
        authorize: @escaping @Sendable (Locale) async throws -> Void
    ) {
        guard session == nil else { return }
        activeSource = source
        session = Task { [weak self, source, authorize] in
            do {
                try await authorize(locale)
            } catch {
                if !Task.isCancelled { self?.fail(error.localizedDescription) }
                return
            }
            guard !Task.isCancelled else { return }
            let (events, sink) = AsyncStream.makeStream(of: VoiceEvent.self)
            source.start(locale: locale, sink: sink)
            for await event in events {
                guard !Task.isCancelled else { break }
                if case .failure(let message) = event {
                    self?.fail(message)
                    return
                }
                if case .listening(let value) = event { self?.isListening = value }
                self?.onEvent(event)
            }
        }
    }

    /// Start fresh recognition without reopening a live microphone.
    public func resetTurn() -> UUID? {
        guard isListening, let activeSource else { return nil }
        let id = UUID()
        activeSource.resetTurn(id)
        return id
    }

    /// Immediately drops queued results, including a pending final transcription.
    public func stop() {
        guard let session else { return }
        session.cancel()
        self.session = nil
        activeSource?.stop()
        activeSource = nil
        isListening = false
        onEvent(.listening(false))
    }

    private func fail(_ message: String) {
        stop()
        onEvent(.failure(message))
    }

    deinit {
        session?.cancel()
        activeSource?.stop()
    }
}

protocol VoiceSource: Sendable {
    func start(locale: Locale, sink: AsyncStream<VoiceEvent>.Continuation)
    func resetTurn(_ id: UUID)
    func stop()
}

struct VoiceError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

enum VoiceAccess {
    static func request(_ locale: Locale) async throws {
        // A command-line build without usage descriptions would be killed by macOS.
        for key in ["NSSpeechRecognitionUsageDescription", "NSMicrophoneUsageDescription"] {
            guard let text = Bundle.main.object(forInfoDictionaryKey: key) as? String, !text.isEmpty else {
                throw VoiceError("Open the bundled app to use voice.")
            }
        }
        _ = try offlineRecognizer(for: locale)
        try Task.checkCancellation()
        var status = SFSpeechRecognizer.authorizationStatus()
        if status == .notDetermined {
            status = await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
            }
        }
        guard status == .authorized else {
            throw VoiceError("Allow Speech Recognition in System Settings → Privacy & Security.")
        }
        try await microphone()
    }

    static func microphone() async throws {
        guard let text = Bundle.main.object(forInfoDictionaryKey: "NSMicrophoneUsageDescription") as? String,
            !text.isEmpty
        else {
            throw VoiceError("Open the bundled app to use voice.")
        }
        try Task.checkCancellation()
        if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
            _ = await AVCaptureDevice.requestAccess(for: .audio)
        }
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
            throw VoiceError("Allow Microphone in System Settings → Privacy & Security.")
        }
    }

    static func offlineRecognizer(for locale: Locale) throws -> SFSpeechRecognizer {
        // Apple may silently substitute the keyboard language for an unsupported locale.
        guard let recognizer = SFSpeechRecognizer(locale: locale),
            recognizer.locale.language.maximalIdentifier == locale.language.maximalIdentifier,
            recognizer.supportsOnDeviceRecognition
        else {
            let name = Locale.current.localizedString(forIdentifier: locale.identifier) ?? locale.identifier
            throw VoiceError(
                "Offline speech is unavailable for \(name). Choose another language or install it in Keyboard → Dictation."
            )
        }
        return recognizer
    }
}
