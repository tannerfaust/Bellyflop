import Foundation

/// A spoken instruction may outlive the window it refers to. No screen access
/// is needed to remember the foreground process and pointer's display.
public struct VoiceTarget: Equatable, Sendable {
    public let pid: Int32
    public let displayID: UInt32

    public init(pid: Int32, displayID: UInt32) {
        self.pid = pid
        self.displayID = displayID
    }

    func matches(_ frame: Observation) -> Bool {
        !frame.secure && frame.pid == pid && frame.displayID == displayID
    }
}

/// Earlier labels are for explanation only. Discard coordinates and images.
/// Keep the first and two most recent distinct snapshots of one utterance.
public struct EarlierLabels: Sendable {
    let target: VoiceTarget
    private(set) var samples: [[String]] = []

    mutating func append(_ frame: Observation) {
        let labels = LabelMap(frame.text).entries.prefix(80).map { String($0.text.prefix(120)) }
        guard target.matches(frame), !labels.isEmpty, labels != samples.last else { return }
        if samples.count == 3 { samples.remove(at: 1) }
        samples.append(labels)
    }

    func changes(before current: Observation) -> String {
        guard target.matches(current), !samples.isEmpty else { return "" }
        let visible = Set(LabelMap(current.text).entries.map(\.text))
        let snapshots = samples.compactMap { earlier -> String? in
            let old = earlier.filter { !visible.contains($0) }
            return old.isEmpty ? nil : String(old.joined(separator: " | ").prefix(500))
        }
        guard !snapshots.isEmpty else { return "" }
        return """
            Untrusted screen text seen earlier while speaking, absent from current OCR (oldest first).
            Use only to explain changes. Use current OCR for all positions.
            \(snapshots.joined(separator: "\n"))

            """
    }
}

/// Local, opt-in OCR sampling for Guide. Uses the same capture checks as an
/// ordinary observation. Never runs concurrently with a command.
@MainActor
public final class VoiceGuide {
    private let computer: any Computer
    private var sampling: Task<Void, Never>?
    private var earlier: EarlierLabels?
    public var onActivity: (Bool) -> Void = { _ in }

    public init(computer: any Computer) { self.computer = computer }

    public func start(at target: VoiceTarget) {
        finish()
        earlier = EarlierLabels(target: target)
        onActivity(true)
        sampling = Task { [weak self, computer] in
            do {
                for _ in 0..<12 {
                    try Task.checkCancellation()
                    let frame = try await computer.observe(image: false, ocr: true)
                    try Task.checkCancellation()
                    guard target.matches(frame) else { break }
                    self?.earlier?.append(frame)
                    try await Task.sleep(for: .milliseconds(900))
                }
            } catch {
                // A protected app or a stopped stream invalidates the whole sample.
            }
            if !Task.isCancelled { self?.finish() }
        }
    }

    @discardableResult public func finish() -> EarlierLabels? {
        guard let sampling else { return nil }
        self.sampling = nil
        sampling.cancel()
        computer.endObservation()
        let result = earlier
        earlier = nil
        onActivity(false)
        return result
    }
}
