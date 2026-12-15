import Flight
import Foundation

/// Each snapshot carries the original PCM, not a speech recognizer's guess.
/// A newer utterance invalidates stale work, even if the older inference finishes.
struct LiveWindow: Sendable {
    enum Stage: Sendable { case preview, final, typed, change, detail }
    let turn: Int
    let stage: Stage
    let pcm: Data
    let jpeg: Data
    var earlier: Data?
    var intermediate: Data?
    var text = ""
    var spoken: Bool { stage == .preview || stage == .final }
}

struct LiveResult: Sendable {
    enum Moment: String, Sendable, CaseIterable { case start, middle, now, sequence }
    let heard: String
    let action: Action?
    var moment: Moment?
    var isAnswer: Bool {
        if case .answer = action { return true }
        return false
    }

    /// Re-read just the selected image. Nothing from this query can drive the Mac.
    func detail(in window: LiveWindow) -> LiveWindow? {
        guard window.stage == .final, isAnswer, let moment else { return nil }
        let selected: Data?
        switch moment {
        case .start: selected = window.earlier
        case .middle: selected = window.intermediate
        case .now: selected = window.jpeg
        case .sequence: return nil
        }
        guard let selected else { return nil }
        return LiveWindow(turn: window.turn, stage: .detail, pcm: Data(), jpeg: selected, text: heard)
    }
}

struct LiveWindows {
    private(set) var turn = 0
    private(set) var speaking = false
    private var lead = Data()
    private var audio = Data()
    private var voiced = 0
    private var quiet = 0
    var canPreview: Bool { speaking && quiet == 0 }
    private var lastPreview = 0
    private var first: Data?
    private var intermediate: Data?
    private var latest: Data?
    private var onset = 0
    private var packet = 0
    private var floor = 0.08
    static let packetSize = 1920
    static let limit = 400  // 24 seconds, below Gemma's audio context

    mutating func frame(_ jpeg: Data) {
        // A short-lived screen can disappear before the next voiced packet.
        // Keep one distinct intervening view, only during this utterance.
        if speaking, let latest, latest != first, latest != jpeg {
            intermediate = latest
        }
        latest = jpeg
    }

    mutating func type(_ text: String) -> LiveWindow? {
        guard let latest else { return nil }
        reset()
        turn += 1
        return LiveWindow(turn: turn, stage: .typed, pcm: Data(), jpeg: latest, text: text)
    }

    mutating func discardSpeech() {
        if speaking { turn += 1 }
        reset()
    }

    private mutating func reset() {
        audio.removeAll(keepingCapacity: false)
        lead.removeAll(keepingCapacity: false)
        packet = 0
        first = nil
        intermediate = nil
        quiet = 0
        voiced = 0
        lastPreview = 0
        onset = 0
        speaking = false
    }

    /// Input comes in 60 ms packets. Keep a 360 ms pre-roll, fire a joint
    /// inference while speech continues, then commit after a short pause.
    mutating func append(_ bytes: Data, level: Double) -> LiveWindow? {
        guard let latest, bytes.count == Self.packetSize, level.isFinite else { return nil }
        let active = level > min(0.57, max(0.27, floor + 0.13))
        if !speaking {
            lead.append(bytes)
            if lead.count > 6 * Self.packetSize { lead.removeFirst(Self.packetSize) }
            if !active { floor = 0.94 * floor + 0.06 * level }
            onset = active ? onset + 1 : 0
            guard onset >= 2 else { return nil }
            turn += 1
            first = latest
            audio = lead
            lead.removeAll()
            speaking = true
            voiced = 1
            packet = 1
        } else {
            audio.append(bytes)
        }
        packet += 1
        if active {
            voiced += 1
            quiet = 0
        } else {
            quiet += 1
        }
        let final = quiet >= 10 || audio.count >= Self.packetSize * Self.limit
        let preview = packet - lastPreview >= (lastPreview == 0 ? 18 : 25) && canPreview
        guard final || preview else { return nil }
        defer { if final { reset() } else { lastPreview = packet } }
        guard voiced >= 3 else { return nil }
        let middle = final && intermediate != latest ? intermediate : nil
        return LiveWindow(
            turn: turn, stage: final ? .final : .preview, pcm: audio, jpeg: latest,
            earlier: first == latest && middle == nil ? nil : first, intermediate: middle)
    }
}
