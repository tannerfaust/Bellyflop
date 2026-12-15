import Flight
import Foundation

/// One request in flight and one replaceable window. Slow hardware must not
/// accumulate a queue of guesses about a screen that no longer exists.
@MainActor final class LocalStream {
    typealias Predict = @MainActor (LiveWindow, [String]) async throws -> LiveResult
    private let predict: Predict
    private var windows = LiveWindows()
    private var task: Task<Void, Never>?
    private var queued: LiveWindow?
    private var history = [String]()
    private var comparisonID: UUID?
    private var anchor: Data?
    private var observedAt: ContinuousClock.Instant?
    private var latest: Data?
    var onSpeech: () -> Void = {}
    var onResult: (LiveWindow, LiveResult) -> Void = { _, _ in }
    var onError: (String) -> Void = { _ in }
    var onWorking: (Bool) -> Void = { _ in }

    init(predict: @escaping Predict) { self.predict = predict }

    func frame(_ jpeg: Data) {
        // Only silent Guide comparisons expire on a new image. Preserve spoken Stop.
        if comparisonID != nil && latest != jpeg { task?.cancel() }
        windows.frame(jpeg)
        latest = jpeg
    }

    /// Guide may explain a new scene during silence. Reading a changed
    /// frame never preempts a question or queues work behind one.
    func noticeChanges(at now: ContinuousClock.Instant = .now) {
        guard let latest else { return }
        guard !windows.speaking, task == nil, let anchor, let observedAt else {
            if task == nil || windows.speaking {
                self.anchor = latest
                self.observedAt = now
            }
            return
        }
        guard latest != anchor, observedAt.duration(to: now) >= .seconds(4) else { return }
        self.observedAt = now
        enqueue(
            LiveWindow(
                turn: windows.turn, stage: .change, pcm: Data(), jpeg: latest, earlier: anchor,
                text: LivePrompt.compare
            ))
    }

    func append(_ data: Data, level: Double) {
        let before = windows.turn
        let next = windows.append(data, level: level)
        if before != windows.turn { interrupt() }
        if let next { enqueue(next) }
    }

    func type(_ text: String) {
        guard let request = windows.type(text) else { return }
        interrupt()
        enqueue(request)
    }

    func discardSpeech() {
        if windows.speaking {
            task?.cancel()
            task = nil
            queued = nil
            onWorking(false)
        }
        windows.discardSpeech()
    }

    func stop() {
        task?.cancel()
        task = nil
        queued = nil
        windows = LiveWindows()
        comparisonID = nil
        anchor = nil
        observedAt = nil
        latest = nil
        history.removeAll()
        onWorking(false)
    }

    private func interrupt() {
        comparisonID = nil
        anchor = nil
        observedAt = nil
        task?.cancel()
        task = nil
        onWorking(false)
        queued = nil
        onSpeech()
    }

    private func enqueue(_ request: LiveWindow) {
        queued = request
        if let task {
            // Only a preview from this same utterance can still be running.
            // A final replaces it without starting another speech turn.
            guard request.stage == .final else { return }
            task.cancel()
        } else {
            onWorking(true)
        }
        let comparison = request.stage == .change ? UUID() : nil
        comparisonID = comparison
        task = Task { [weak self] in
            guard let self else { return }
            while !Task.isCancelled, var input = queued {
                queued = nil
                if input.stage == .preview {
                    guard windows.canPreview, let latest else { continue }
                    // A queued preview may already be stale. Keep its speech (including Stop)
                    // and the original screen. Only a final can include the intervening view.
                    if input.jpeg != latest {
                        let first = input.earlier ?? input.jpeg
                        input = LiveWindow(
                            turn: input.turn, stage: .preview, pcm: input.pcm, jpeg: latest,
                            earlier: first == latest ? nil : first)
                    }
                }
                do {
                    let output = try await predict(input, history)
                    guard !Task.isCancelled else { break }
                    guard windows.turn == input.turn else { continue }
                    if input.stage == .preview {
                        guard windows.speaking else { continue }
                        // A new frame invalidates visual guidance, never a spoken Stop.
                        if latest != input.jpeg && !LiveSession.stopPhrase(output.heard) { continue }
                    }
                    if input.stage != .preview && input.stage != .change,
                        case .answer(let message) = output.action
                    {
                        history = Array(
                            (history + [
                                "User: " + String(output.heard.prefix(400)),
                                "Assistant: " + String(message.prefix(400)),
                            ]).suffix(6))
                    }
                    onResult(input, output)
                } catch {
                    if !Task.isCancelled && windows.turn == input.turn && input.stage != .preview
                        && input.stage != .change
                    {
                        onError(error.localizedDescription)
                    }
                }
            }
            // Drain a cancelled comparison before starting another. A user turn
            // takes over immediately and owns its own busy state.
            if Task.isCancelled {
                guard let comparison, comparisonID == comparison else { return }
                queued = nil
            } else if comparison != nil {
                anchor = latest
            }
            comparisonID = nil
            task = nil
            onWorking(false)
        }
    }
}
