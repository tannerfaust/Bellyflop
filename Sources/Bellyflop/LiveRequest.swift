/// Local evidence for a hosted proposal. A completed socket write is necessary
/// for a typed request but does not establish which request produced a tool call.
struct LiveRequest {
    enum Evidence: Equatable {
        case awaitingTranscript
        case unavailable
        case goal(String)
    }

    private var queued = 0
    private var crossedBoundary = false
    private var awaitingCompletion = false
    var sendingText: Bool { queued > 0 }
    var canShowSpeech: Bool { !sendingText && !awaitingCompletion && !crossedBoundary }
    private var typed: String?
    private var speech = ""
    private var overflow = false
    private(set) var waitingID: String?

    var evidence: Evidence {
        guard canShowSpeech, !overflow else { return .unavailable }
        if let typed { return speech.isEmpty ? .goal(typed) : .unavailable }
        return speech.isEmpty ? .awaitingTranscript : .goal(speech)
    }

    // The sender drains in FIFO order. Two identical redirects still require two writes.
    mutating func enqueue(_ text: String) {
        if !sendingText { crossedBoundary = awaitingCompletion }
        queued += 1
        typed = text
        speech = ""
        overflow = text.utf8.count > 8000
    }

    mutating func sent() {
        if queued > 0 { queued -= 1 }
    }

    func caption(adding fragment: String) -> String {
        String((speech + fragment).suffix(2000))
    }

    /// Captions can scroll. A clipped or mixed request cannot authorize a proposal.
    mutating func appendSpeech(_ fragment: String) -> String {
        speech += fragment
        if speech.utf8.count > 8000 {
            overflow = true
            speech = String(speech.suffix(2000))
        }
        return String(speech.suffix(2000))
    }

    mutating func beginWait(_ id: String) -> Bool {
        guard waitingID == nil, evidence != .unavailable else { return false }
        waitingID = id
        return true
    }

    mutating func clearWait() { waitingID = nil }

    // Every blocking proposal needs a result unless the provider has cancelled it.
    mutating func finishTurn(interrupted: Bool = false) -> String? {
        defer { clearWait() }
        // An interruption and the following completion close one turn.
        // A write can finish between them. Carry its ambiguity through both
        // events, so a late transcript cannot authorize the old request.
        crossedBoundary =
            sendingText || (interrupted && typed != nil) || (awaitingCompletion && crossedBoundary)
        awaitingCompletion = interrupted
        typed = nil
        speech = ""
        overflow = false
        return waitingID
    }
}
