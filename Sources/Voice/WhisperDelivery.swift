import Foundation

/// The microphone's serial queue orders decoder callbacks, speech onset and the deadline.
final class WhisperDelivery: @unchecked Sendable {
    private let queue: DispatchQueue
    private let isStopPhrase: (@Sendable (String) -> Bool)?
    private var pending: (id: UUID, send: @Sendable () -> Void)?

    init(queue: DispatchQueue, isStopPhrase: (@Sendable (String) -> Bool)?) {
        self.queue = queue
        self.isStopPhrase = isStopPhrase
    }

    func send(_ event: VoiceEvent, possibleOnset: Bool, to sink: AsyncStream<VoiceEvent>.Continuation) {
        dispatchPrecondition(condition: .onQueue(queue))
        pending = nil
        guard possibleOnset, case .final(let words) = event, let isStopPhrase, !isStopPhrase(words) else {
            sink.yield(event)
            return
        }
        let id = UUID()
        pending = (id, { sink.yield(event) })
        // Bound the wait to one onset window even if no more audio arrives.
        queue.asyncAfter(deadline: .now() + .milliseconds(160)) { [weak self] in
            guard let self, pending?.id == id else { return }
            release()
        }
    }

    func release() {
        dispatchPrecondition(condition: .onQueue(queue))
        let held = pending
        pending = nil
        held?.send()
    }

    func cancel() {
        dispatchPrecondition(condition: .onQueue(queue))
        pending = nil
    }
}
