import Foundation

/// The transcript and microphone can arrive at different rates. Require both quiet audio
/// and stable words before asking Speech to resolve an utterance.
struct Utterance {
    enum Decision { case listen, finish, timedOut }

    let started: TimeInterval
    private(set) var finishingSince: TimeInterval?
    private(set) var partial = ""
    private var announced = false
    private var lastChange: TimeInterval = 0
    private var lastVoice: TimeInterval = 0

    init(started: TimeInterval) {
        self.started = started
    }

    mutating func transcription(_ text: String, final: Bool, at time: TimeInterval) -> [VoiceEvent] {
        // Apple can return punctuation alone or withdraw and replace a previous partial.
        let words =
            text.contains(where: { $0.isLetter || $0.isNumber })
            ? text.trimmingCharacters(in: .whitespacesAndNewlines) : ""
        if final {
            if words.isEmpty { return announced ? [.discarded] : [] }
            return [.final(words)]
        }
        guard words != partial else { return [] }
        partial = words
        lastChange = time
        if !announced && !words.isEmpty {
            announced = true
            return [.speechBegan, .partial(words)]
        }
        return [.partial(words)]
    }

    mutating func observe(decibels: Float, at time: TimeInterval) -> Decision {
        if let finishingSince {
            return time - finishingSince >= 2 ? .timedOut : .listen
        }
        if decibels.isFinite && decibels > -38 { lastVoice = time }
        let paused = !partial.isEmpty && time - lastChange >= 0.8 && time - lastVoice >= 0.65
        // Renew long-running requests before Speech's one-minute limit.
        guard paused || time - started >= 55 else { return .listen }
        finishingSince = time
        return .finish
    }

    static func level(decibels: Float) -> Double {
        guard decibels.isFinite else { return 0 }
        return min(1, max(0, (Double(decibels) + 60) / 54))
    }
}
