import Foundation
import Testing

@testable import Flight

@MainActor
final class TestComputer: Computer {
    struct Capture: Equatable { let image, ocr: Bool }
    var labels = ""
    var secure = false
    var captures: [Capture] = []
    var actions: [Action] = []
    var performedOn: [Observation] = []
    var clearCount = 0
    var endedAt: [Int] = []
    var edits: [MarkEdit] = []
    var pid: Int32 = 42
    var displayID: UInt32 = 7
    var imageData = Data([1, 2, 3])
    func endObservation() { endedAt.append(captures.count) }
    func restyleLastMark(color: String?, background: String?) throws {
        edits.append(.style(color: color, background: background))
    }
    func resizeLastMark(larger: Bool) throws { edits.append(.size(larger: larger)) }
    func removeLastMark() throws { edits.append(.remove) }
    var failure: FlightError?
    var beforeFrame: (() async -> Void)?

    func observe(image: Bool, ocr: Bool) async throws -> Observation {
        captures.append(Capture(image: image, ocr: ocr))
        await beforeFrame?()
        return Observation(
            app: "Editor", pid: pid, displayID: displayID,
            jpeg: image ? imageData : nil,
            text: ocr ? labels : "", secure: secure)
    }

    var pins = 0
    func pinKeyboardTarget() throws -> VoiceTarget? {
        pins += 1
        return VoiceTarget(pid: pid, displayID: displayID)
    }
    var noField = false
    var blockStep: NamedStep?
    func prepareNamedStep(_ step: NamedStep, on scene: Observation) throws {
        if step == blockStep { throw FlightError.message("Missing control") }
    }
    var formCheck: ((String, Int) throws -> Void)?
    func checkFormField(_ label: String, characters: Int, on scene: Observation) throws {
        guard let formCheck else { throw FlightError.message("Unexpected form input.") }
        try formCheck(label, characters)
    }
    var findField: Observation?
    var findUnchanged = false
    func checkTypingTarget(on scene: Observation) throws {
        if noField { throw FlightError.message("Click a text field first.") }
    }
    func observeFindField(after scene: Observation) async throws -> Observation {
        if findUnchanged { throw FlightError.message("No new Find field.") }
        return findField ?? scene
    }
    func perform(_ action: Action, on scene: Observation, pace: Pace) async throws {
        if let failure { throw failure }
        actions.append(action)
        performedOn.append(scene)
    }

    func clear() { clearCount += 1 }
}

@MainActor
final class TestReasoner: Reasoner {
    var requests: [Request] = []
    var replies: [Reply] = []
    var suspended: (() async -> Reply)?

    func predict(_ request: Request) async throws -> Reply {
        requests.append(request)
        if let suspended { return await suspended() }
        guard !replies.isEmpty else { throw FlightError.message("Unexpected model request") }
        return replies.removeFirst()
    }
}

@MainActor
final class FlightFixture {
    let mac = TestComputer()
    let model = TestReasoner()
    let runner: Runner
    var settings = Settings()
    var yielded = 0
    var reported: [Action] = []
    private let transitions = AsyncStream.makeStream(of: Phase.self)

    init(_ replies: [String] = []) {
        settings.pace = .fast
        model.replies = replies.map { Reply($0) }
        runner = Runner(computer: mac, model: model)
        runner.onPhase = { [weak self] in self?.transitions.continuation.yield($0) }
        runner.onAction = { [weak self] in self?.reported.append($0) }
        runner.yieldFocus = { [weak self] in self?.yielded += 1 }
    }

    /// Ignore transient status text and await the next decision or terminal state.
    func next(_ goal: String? = nil) async throws -> Phase {
        if let goal { runner.submit(goal, settings: settings) }
        for await state in transitions.stream {
            if case .running = state { continue }
            return state
        }
        throw FlightError.message("Session ended before a result arrived")
    }

    func failure(_ goal: String? = nil) async throws -> String {
        let state = try await next(goal)
        guard case .failed(let reason) = state else {
            throw FlightError.message("Expected failure, got \(state)")
        }
        return reason
    }

    func approval(_ goal: String? = nil) async throws -> Approval {
        let state = try await next(goal)
        guard case .approval(let approval) = state else {
            throw FlightError.message("Expected approval, got \(state)")
        }
        return approval
    }
}

extension Runner {
    func approve() {
        if case .approval(let current) = phase { approve(current) }
    }
}
