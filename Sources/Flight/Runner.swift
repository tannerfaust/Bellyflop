import Foundation

public enum Mode: String, CaseIterable, Codable, Sendable {
    case guide, review, assist, fullAccess

    public var title: String { self == .fullAccess ? "Full Access" : rawValue.capitalized }
}
public enum Sight: String, CaseIterable, Codable, Sendable { case off, text, vision }

public struct Settings: Sendable {
    public var mode = Mode.review
    public var pace = Pace.balanced
    public var sight = Sight.off
    /// Leave enabled unless the client knows the planner needs setup.
    public var allowLabelFallback = true
    public var preferences = ""
    public var classifier = false
    public var rules = ""
    public var maxSteps = 12
    public var maxCalls = 40
    // Practice has one synthetic task and grants both roles together.
    // Ordinary requests grant each role separately, even on the same host.
    public enum ClassifierSharing: Equatable, Sendable {
        case withPlanner, local
        case remote(String)
    }
    public var destination: String?
    public var classifierSharing = ClassifierSharing.withPlanner

    public var classifierHost: String? {
        switch classifierSharing {
        case .withPlanner: destination
        case .local: nil
        case .remote(let host): host
        }
    }

    public init() {}
}

public struct Approval: Identifiable, Sendable, Equatable {
    public enum Kind: Equatable, Sendable { case action, sharing, budget }
    public let kind: Kind
    public let id = UUID()
    public let title: String
    public let detail: String
    public let point: Point?
    public let displayID: UInt32
    public let button: String
    public init(
        _ title: String, _ detail: String, point: Point? = nil, displayID: UInt32 = 0,
        button: String = "Allow once", kind: Kind = .action
    ) {
        self.kind = kind
        self.title = title
        self.detail = detail
        self.point = point
        self.displayID = displayID
        self.button = button
    }
}

public enum Phase: Equatable, Sendable {
    case idle
    case running(String)
    case approval(Approval)
    case paused
    case done(String)
    case failed(String)
    public var active: Bool {
        switch self {
        case .running, .approval: true
        default: false
        }
    }
}

public enum Policy {
    fileprivate static let inAppKeys: Set<String> = [
        "left", "right", "up", "down", "tab", "cmd+f", "cmd+a", "cmd+l", "pageup", "pagedown",
    ]

    public static func decision(_ action: Action, mode: Mode, direct: Bool) -> Verdict {
        guard action.controlsMac else { return .allow }
        guard mode != .guide else { return .block }
        if case .visit = action, !direct { return .block }
        if case .named = action, !direct { return .block }
        if mode == .fullAccess { return .allow }
        switch action {
        case .visit: return .review
        case .open(let app):
            if direct
                || (mode == .assist
                    && ["notes", "calculator", "safari", "finder", "textedit", "preview", "calendar"].contains(
                        app.lowercased()))
            {
                return .allow
            }
        case .move, .scroll: if direct || mode == .assist { return .allow }
        case .key(let chord):
            if mode == .assist && inAppKeys.contains(chord.lowercased()) { return .allow }
        default: break
        }
        return .review
    }
}

@MainActor public final class Runner {
    public var onPhase: (Phase) -> Void = { _ in }
    public var onAction: (Action) -> Void = { _ in }
    public var yieldFocus: () -> Void = {}
    public private(set) var phase = Phase.idle {
        didSet { onPhase(phase) }
    }
    // A completed turn does not imply the app accepted the requested edit.
    public enum ResultKind: String, Sendable {
        case reply = "Bellyflop"
        case clarification = "Model question"
        case unverifiedReport = "Unverified model report"
    }
    public private(set) var resultKind = ResultKind.reply
    /// Only a request or reply failure suggests model setup. Never retain the error or reply.
    package enum ModelRole { case planner, classifier }
    package private(set) var failedModel: ModelRole?
    package var isModelRefusal: (any Error) -> Bool = { _ in false }
    public private(set) var history: [String] = []
    public private(set) var calls = 0
    public private(set) var tokens = 0
    public private(set) var lastGoal = ""
    public private(set) var inputStarted = false
    public var canResume: Bool { phase == .paused && !inputStarted && !lastGoal.isEmpty }
    private var pendingHistoryGoal: String?
    private var allowedDestination: String?
    private var allowedClassifier: String?
    private var halfwayAcknowledged = false
    private let computer: any Computer
    private let model: any Reasoner
    private var task: Task<Void, Never>?
    private var consent: CheckedContinuation<Bool, Never>?
    private var generation: UInt64 = 0
    // A verified direct Find field is valid only through review and its revisions.
    private var pendingFindField: Observation?
    // Retain only the name and scope of a local match for one follow-up.
    // Never reuse its position or an old image.
    private struct Highlight {
        let label: String
        let scope: VoiceTarget
        let expires: ContinuousClock.Instant
    }
    private var highlight: Highlight?

    public init(computer: any Computer, model: any Reasoner) {
        self.computer = computer
        self.model = model
    }
    private func cancel(keepingFindField: Bool = false) {
        generation &+= 1
        highlight = nil
        pendingHistoryGoal = nil
        resultKind = .reply
        failedModel = nil
        if !keepingFindField {
            pendingFindField = nil
            computer.endObservation()
        }
        task?.cancel()
        task = nil
        let waiting = consent
        consent = nil
        waiting?.resume(returning: false)
    }
    public func stop() {
        cancel()
        phase = .idle
    }
    public func pause(forSpeech: Bool = false) {
        // Moving to a review button is expected. Starting a new utterance
        // instead withdraws that proposal before the transcript arrives.
        switch phase {
        case .running: break
        case .approval(let approval) where forSpeech && approval.kind != .budget: break
        default: return
        }
        cancel()
        phase = .paused
    }
    public func resume(settings: Settings) {
        guard canResume else { return }
        // Restart observation and policy. Never reuse a plan, an approved
        // coordinate or a command that may have partially posted input.
        submit(lastGoal, settings: settings)
    }

    public func approve(_ proposal: Approval) {
        guard case .approval(let current) = phase, current.id == proposal.id,
            let waiting = consent
        else { return }
        consent = nil
        if proposal.kind == .action { pendingFindField = nil }
        phase = .running("Continuing…")
        waiting.resume(returning: true)
    }
    public func reset() {
        stop()
        history.removeAll()
        lastGoal = ""
        computer.clear()
        allowedDestination = nil
        allowedClassifier = nil
        calls = 0
        tokens = 0
        halfwayAcknowledged = false
    }

    private static let guideOnly = FlightError.message(
        "Guide mode only shows you where. Choose Review or Assist to control apps.")

    private func checkBudget(_ settings: Settings) throws {
        guard calls < settings.maxCalls else {
            throw FlightError.message("Session request limit reached. Start a new session to continue.")
        }
    }

    // Reject impossible controls before pinning a field or reading a screen.
    // perform still validates every resolved step against the current scene.
    private func preflight(_ command: Command, settings: Settings) throws {
        switch command {
        case .act(let action) where action.controlsMac:
            try action.validate()
        case .find(let query):
            guard settings.maxSteps >= 2 else {
                throw FlightError.message("Find needs two steps. Increase the step limit in Controls.")
            }
            try Action.type(query).validate()
            if pendingFindField == nil, settings.mode != .guide, settings.classifier,
                settings.maxCalls < calls + 2
            {
                throw FlightError.message(
                    "Find needs two classifier requests. Start a new session to continue.")
            }
        case .workflow(let steps, _):
            guard steps.count <= settings.maxSteps,
                !settings.classifier || settings.maxCalls >= calls + steps.count
            else {
                throw FlightError.message(
                    "This request needs \(steps.count) steps. Check the session limits first.")
            }
            for step in steps { try Action.named(step).validate() }
        case .fill(let fields):
            let required = 2 * fields.count - 1
            guard required <= settings.maxSteps,
                !settings.classifier || settings.maxCalls >= calls + required
            else {
                throw FlightError.message("This form needs \(required) steps. Check the session limits first.")
            }
        case .locate(_, nil), .clickPrevious: break
        default: return
        }
        guard settings.mode != .guide else { throw Self.guideOnly }
        if settings.classifier {
            try model.validate(review: true)
            try checkBudget(settings)
        }
    }

    public func submit(
        _ input: String, settings: Settings, earlier: EarlierLabels? = nil, expectedTarget: VoiceTarget? = nil
    ) {
        let goal = input.trimmed
        guard !goal.isEmpty else { return }
        let command = Command.parse(goal)
        if command == .stop {
            stop()
            return
        }
        // Resubmitting a Find during its text review replaces only that pending text.
        // A second Command-F may refocus the same element and lose the verified field.
        let revisingFind: Bool
        if case .find = command {
            revisingFind = pendingFindField != nil && goal.utf8.count <= 8000
        } else {
            revisingFind = false
        }
        let previous = command == .clickPrevious ? highlight : nil
        cancel(keepingFindField: revisingFind)
        guard goal.utf8.count <= 8000 else {
            phase = .failed("Shorten your request to 8,000 bytes.")
            return
        }
        let current = generation
        inputStarted = revisingFind
        lastGoal = goal
        // Capture the destination in this actor turn. The first observation
        // can run after the user has already moved to a different app.
        let target: VoiceTarget?
        do {
            if command == .model, Command.isQuotedExample(goal) {
                throw FlightError.message(
                    "Add what you want to do with the text, or remove the quotation marks to run it.")
            }
            try preflight(command, settings: settings)
            let pinned: VoiceTarget?
            if let browser = command.workflowBrowser {
                pinned = try computer.pinBrowserTarget(browser)
            } else {
                pinned =
                    command.needsKeyboardTarget && settings.mode != .guide
                    ? try computer.pinKeyboardTarget() : nil
            }
            if let expectedTarget, let pinned, expectedTarget != pinned {
                throw FlightError.message("The destination changed. Select the field and try again.")
            }
            target = expectedTarget ?? pinned
            if let pendingFindField, target?.matches(pendingFindField) != true {
                throw FlightError.message("The search target changed. No search text was entered.")
            }
        } catch {
            pendingFindField = nil
            computer.endObservation()
            phase = .failed(error.localizedDescription)
            return
        }
        task = Task {
            guard current == generation else { return }
            do {
                try Task.checkCancellation()
                let mayUseLabels =
                    settings.mode == .guide && settings.sight != .off && settings.destination == nil
                let result = try await execute(
                    command, goal: goal, settings: settings, earlier: mayUseLabels ? earlier : nil,
                    target: target, previous: previous)
                try Task.checkCancellation()
                guard current == generation else { return }
                remember("\(resultKind.rawValue): \(result)")
                phase = .done(result)
            } catch {
                guard current == generation else { return }
                pendingFindField = nil
                pendingHistoryGoal = nil
                phase = .failed(error.localizedDescription)
            }
            if current == generation { task = nil }
        }
        phase = .running("Starting…")
    }

    /// A live provider may propose one untrusted step. A spoken hypothesis
    /// can never enter the direct-command path or be resumed as a new task.
    public func proposeLive(
        _ action: Action, heard: String, target: VoiceTarget, jpeg: Data,
        settings: Settings, validate: @escaping @MainActor (Action, Data, Observation) throws -> Void
    ) {
        cancel()
        let current = generation
        inputStarted = false
        lastGoal = ""
        if settings.mode != .guide {
            do {
                switch action {
                case .type, .key:
                    if let pinned = try computer.pinKeyboardTarget(), pinned != target {
                        throw FlightError.message("The active app or display changed. Start Live again.")
                    }
                default: break
                }
            } catch {
                computer.endObservation()
                phase = .failed(error.localizedDescription)
                return
            }
        }
        task = Task {
            guard current == generation else { return }
            do {
                try Task.checkCancellation()
                guard settings.sight == .vision, !jpeg.isEmpty else {
                    throw FlightError.message("Live requires Vision. Check screen access.")
                }
                guard heard.utf8.count <= 8000 else {
                    throw FlightError.message("Shorten the Live request to 8,000 bytes and try again.")
                }
                guard !action.controlsMac || !heard.trimmed.isEmpty else {
                    throw FlightError.message("No user request was available for this step.")
                }
                switch action {
                case .answer, .ask, .wait: throw FlightError.message("Expected a desktop step.")
                default: break
                }
                try action.validate()
                let frame = try await scene(.vision)
                guard target.matches(frame) else {
                    throw FlightError.message("The active app or display changed. Start Live again.")
                }
                try validate(action, jpeg, frame)
                var safe = settings
                if safe.mode == .assist { safe.mode = .review }
                try await perform(action, heard, frame, safe, direct: false, live: true)
                try Task.checkCancellation()
                guard current == generation else { return }
                if case .type = action {
                    phase = .done("Typed the requested text.")
                } else {
                    phase = .done(action.summary)
                }
            } catch {
                guard current == generation else { return }
                phase = .failed(error.localizedDescription)
            }
            if current == generation {
                computer.endObservation()
                task = nil
            }
        }
        phase = .running("Checking the current screen…")
    }

    private func remember(_ line: String) {
        // Commit the goal with the first completed step or reply. A cancelled
        // sharing prompt must neither enter future requests nor evict an older turn.
        if let pendingHistoryGoal {
            history.append(String("You: \(pendingHistoryGoal)".prefix(2000)))
            self.pendingHistoryGoal = nil
        }
        history.append(String(line.prefix(2000)))
        if history.count > 32 { history.removeFirst(history.count - 32) }
    }
    private func requestApproval(_ approval: Approval) async throws {
        try Task.checkCancellation()
        let accepted = await withCheckedContinuation { continuation in
            consent = continuation
            phase = .approval(approval)
        }
        try Task.checkCancellation()
        guard accepted else { throw CancellationError() }
    }

    private enum Purpose { case planning, check, liveCheck }

    /// Returns whether a sharing or budget prompt interrupted this request.
    @discardableResult
    private func authorize(_ settings: Settings, for purpose: Purpose = .planning) async throws -> Bool {
        var prompted = false
        try Task.checkCancellation()
        try model.validate(review: purpose != .planning)
        try checkBudget(settings)
        switch (purpose, settings.classifierSharing) {
        case (.liveCheck, _):
            if let destination = settings.classifierHost {
                try await requestApproval(
                    Approval(
                        "Check this step with \(destination)?",
                        "Share this request’s transcript, app name, classifier rules and proposed step with the classifier. No screen or audio is sent to it.",
                        button: "Share once", kind: .sharing))
                prompted = true
            }
        case (.check, .local):
            break
        case (.check, .remote(let host)):
            if allowedClassifier != host {
                try await requestApproval(
                    Approval(
                        "Check actions with \(host)?",
                        "The classifier receives your request, app name, rules and proposed action, including text to type. It receives no screen images or audio.",
                        button: "Allow session", kind: .sharing))
                allowedClassifier = host
                prompted = true
            }
        case (.planning, _), (.check, .withPlanner):
            if let destination = settings.destination, allowedDestination != destination {
                try await requestApproval(
                    Approval(
                        "Share with \(destination)?",
                        "The planner can receive requests, preferences, recent turns and selected screen context. Check visible windows for private content. Audio stays on this Mac.",
                        button: "Allow session", kind: .sharing))
                allowedDestination = destination
                prompted = true
            }
        }
        if calls >= settings.maxCalls / 2 + settings.maxCalls % 2 && !halfwayAcknowledged {
            try await requestApproval(
                Approval(
                    "Halfway through the request budget",
                    "\(calls) of \(settings.maxCalls) requests used. Provider charges may apply.",
                    button: "Continue", kind: .budget))
            halfwayAcknowledged = true
            prompted = true
        }
        // The managed model list may have changed during approval.
        if prompted { try model.validate(review: purpose != .planning) }
        return prompted
    }

    private func confirmSharing(
        _ frame: Observation, sight: Sight, with host: String
    ) async throws {
        let data =
            switch sight {
            case .off: "the app name"
            case .text: "the app name and text from this display"
            case .vision: "the app name, screen text and an image of this entire display"
            }
        let app = frame.app.prefix(60).components(separatedBy: .controlCharacters).joined(separator: " ")
        try await requestApproval(
            Approval(
                "Continue sharing with \(host)?",
                "The app or display changed. Share \(data) while “\(app)” is active here?",
                displayID: frame.displayID, button: "Share here", kind: .sharing))
    }

    private func predict(
        _ request: Request, settings: Settings, liveReview: Bool = false,
        recheck: () throws -> Void = {}
    ) async throws -> String {
        let purpose: Purpose = liveReview ? .liveCheck : request.review ? .check : .planning
        // Focus can move during consent. Recheck before sharing text or charging a call.
        if try await authorize(settings, for: purpose) { try recheck() }
        calls += 1
        phase = .running(request.review ? "Checking the next step…" : "Thinking…")
        try Task.checkCancellation()
        let reply: Reply
        do {
            reply = try await model.predict(request)
        } catch {
            if !Task.isCancelled, !(error is CancellationError), !isModelRefusal(error) {
                failedModel = request.review ? .classifier : .planner
            }
            throw error
        }
        try Task.checkCancellation()
        tokens += min(max(0, reply.tokens), 10_000_000)
        return reply.text
    }

    private func scene(_ sight: Sight) async throws -> Observation {
        try Task.checkCancellation()
        if sight != .off { phase = .running("Reading the screen…") }
        try Task.checkCancellation()
        let frame = try await computer.observe(image: sight == .vision, ocr: sight != .off)
        try Task.checkCancellation()
        if frame.secure { throw FlightError.message("Leave the secure field and try again.") }
        return frame
    }

    /// A shortcut alone is not evidence that the document now has a Find field.
    private func findField(after origin: Observation) async throws -> Observation {
        try Task.checkCancellation()
        phase = .running("Looking for the Find field…")
        try Task.checkCancellation()
        let field = try await computer.observeFindField(after: origin)
        try Task.checkCancellation()
        guard VoiceTarget(pid: origin.pid, displayID: origin.displayID).matches(field) else {
            throw FlightError.message("The search target changed. No search text was entered.")
        }
        return field
    }

    private func execute(
        _ command: Command, goal: String, settings: Settings, earlier: EarlierLabels?, target: VoiceTarget?,
        previous: Highlight?
    ) async throws -> String {
        func directScene() async throws -> Observation {
            let frame = try await scene(.off)
            if let target, !target.matches(frame) {
                throw FlightError.message("The destination changed. Select the field and try again.")
            }
            return frame
        }
        let prior = history
        switch command {
        // Keep typed content and searches out of future prompts.
        case .act(.type), .find, .fill, .workflow: break
        default: pendingHistoryGoal = goal
        }
        switch command {
        case .stop: throw CancellationError()
        case .act(.answer(let answer)): return answer
        case .act(let a):
            let frame = try await directScene()
            try await perform(a, goal, frame, settings, direct: true)
            if case .type = a { return "Typed the requested text." }
            if case .visit(let visit) = a {
                return "Sent \(visit.url.absoluteString) to \(visit.browser.rawValue)."
            }
            return a.summary
        case .workflow(let steps, _):
            for (index, step) in steps.enumerated() {
                let frame = try await directScene()
                do {
                    try computer.prepareNamedStep(step, on: frame)
                    try await perform(.named(step), goal, frame, settings, direct: true)
                } catch is CancellationError { throw CancellationError() } catch {
                    throw FlightError.message(
                        "Step \(index + 1) of \(steps.count) · \(error.localizedDescription)")
                }
            }
            return "Performed \(steps.count) \(steps.count == 1 ? "step" : "steps"). Check the result."
        case .fill(let fields):
            var frame = try await directScene()
            for (index, field) in fields.enumerated() {
                if index != 0 {
                    let last = fields[index - 1]
                    try await perform(.key("tab"), goal, frame, settings, direct: true, form: last)
                    try await Task.sleep(for: .milliseconds(200))
                    frame = try await directScene()
                }
                try await perform(.type(field.value), goal, frame, settings, direct: true, form: field)
                try await Task.sleep(for: .milliseconds(120))
                try computer.checkFormField(field.label, characters: field.value.utf16.count, on: frame)
            }
            return "Entered text in \(fields.count) \(fields.count == 1 ? "field" : "fields")."
        case .find(let query):
            let field: Observation
            if let pendingFindField {
                field = pendingFindField
            } else {
                let origin = try await directScene()
                try await perform(
                    .key("cmd+f"), goal, origin, settings, direct: true, followedBySearchText: true)
                field = try await findField(after: origin)
            }
            pendingFindField = field
            try await perform(.type(query), goal, field, settings, direct: true)
            return "Entered the search text."
        case .watchUntil(let condition):
            return try await watchUntil(condition, settings: settings)
        case .read, .watch, .locate, .clickPrevious:
            guard settings.sight != .off else {
                throw FlightError.message("Choose Text or Vision to read the screen.")
            }
            if let reply = try await locate(command, goal: goal, settings: settings, previous: previous) {
                return reply
            }
            // A local label miss can lead to a remote planner. Discard the
            // old stream before asking permission for a new observation.
            computer.endObservation()
            guard settings.allowLabelFallback else {
                throw FlightError.message("No visible match. Try the exact on-screen text.")
            }
        case .edit(let change):
            try Task.checkCancellation()
            switch change {
            case .remove:
                try computer.removeLastMark()
                return "Removed the last drawing."
            case .size(let larger):
                try computer.resizeLastMark(larger: larger)
                return larger ? "Enlarged the drawing." : "Reduced the drawing."
            case .style(let color, let background):
                try computer.restyleLastMark(color: color, background: background)
                return "Updated the last drawing."
            }
        case .model: break
        }
        var settings = settings
        if case .locate = command { settings.mode = .guide }
        // Waiting or correcting a reply must not take a request to another app or display.
        var planningTarget: VoiceTarget?
        var mayNavigate = false
        func planningScene() async throws -> Observation {
            let changed = FlightError.message("The app or display changed. Check the result before continuing.")
            var frame = try await scene(settings.sight)
            if let previous = planningTarget, !previous.matches(frame) {
                guard mayNavigate else { throw changed }
                if let host = settings.destination, settings.sight != .off || previous.pid != frame.pid {
                    // Never send pixels or text captured before the new grant.
                    let next = VoiceTarget(pid: frame.pid, displayID: frame.displayID)
                    computer.endObservation()
                    try await confirmSharing(frame, sight: settings.sight, with: host)
                    frame = try await scene(settings.sight)
                    guard next.matches(frame) else { throw changed }
                }
            }
            mayNavigate = false
            planningTarget = VoiceTarget(pid: frame.pid, displayID: frame.displayID)
            return frame
        }
        var plan = Instructions(goal)
        var steps: [String] = []
        var previous: Action?
        var lastInput: Action?
        var repeats = 0
        for _ in 0..<max(1, min(settings.maxSteps, 40)) {
            // No remote frame may predate the user's permission to share it.
            try await authorize(settings)
            var frame = try await planningScene()
            var correction: String?
            var action: Action?
            for attempt in 0...1 {
                if attempt > 0, calls >= settings.maxCalls / 2 + settings.maxCalls % 2, !halfwayAcknowledged {
                    try await authorize(settings)
                    frame = try await planningScene()
                }
                let request = try Planner.request(
                    goal: settings.mode == .guide ? goal : plan.current, preferences: settings.preferences,
                    scene: frame,
                    history: prior + steps, guide: settings.mode == .guide, previousError: correction,
                    earlier: earlier)
                let reply = try await predict(request, settings: settings)
                do {
                    action = try Planner.decode(reply)
                    break
                } catch  where attempt == 0 {
                    correction = error.localizedDescription
                } catch {
                    failedModel = .planner
                    throw error
                }
            }
            guard let action else { throw FlightError.message("No step returned.") }
            if settings.sight == .off && action.target != nil {
                throw FlightError.message("Turn on Text or Vision before the model targets a screen position.")
            }
            let label = action.target.map { computer.label(at: $0, in: frame) } ?? ""
            if settings.mode != .guide { try plan.checkNext(action, near: label) }
            repeats = action == previous ? repeats + 1 : 0
            guard repeats < 2, !(action == lastInput && needsSingleUse(action)) else {
                throw FlightError.message(
                    "Stopped before repeating the same step. Check the result and give a new instruction.")
            }
            if case .type = action, case .type = lastInput {
                throw FlightError.message("Select the next field before entering more text.")
            }
            previous = action
            switch action {
            case .answer(let text):
                if inputStarted { resultKind = .unverifiedReport }
                return text
            case .ask(let text):
                resultKind = .clarification
                return text
            case .wait(let ms):
                phase = .running("Waiting for \(frame.app)…")
                try await Task.sleep(for: .milliseconds(ms))
            default:
                var step = settings
                if step.mode == .assist && plan.needsLaunchReview(action) { step.mode = .review }
                try await perform(action, goal, frame, step, direct: false)
                if !action.controlsMac { return action.summary }
                // A completed navigation step can intentionally switch apps.
                switch action {
                case .key(let chord) where Policy.inAppKeys.contains(chord.lowercased()): break
                case .open, .click, .key, .drag: mayNavigate = true
                default: break
                }
                lastInput = action
                if case .key(let chord) = action, chord.lowercased() == "cmd+f" {
                    _ = try await findField(after: frame)
                } else {
                    try await Task.sleep(
                        for: .milliseconds(
                            settings.pace == .fast ? 160 : settings.pace == .balanced ? 360 : 760))
                }
            }
            plan.didPerform(action, near: label)
            steps.append(
                "Performed: " + action.summary + (label.isEmpty ? "" : " (screen label: " + label + ")"))
        }
        throw FlightError.message("Reached the step limit. Check the result before continuing.")
    }

    /// The first observation fixes the scope for both kinds of watch.
    private struct WatchScope {
        private var origin: (Int32, UInt32)?

        mutating func check(_ frame: Observation) throws {
            let target = (frame.pid, frame.displayID)
            if let origin, origin != target {
                throw FlightError.message("The app or display changed. Start watching again if needed.")
            }
            origin = target
        }
    }

    /// Only inspect a bounded number of fresh observations. This path has
    /// no way to post an input event, even if a model returns one.
    private func watchUntil(_ condition: String, settings: Settings) async throws -> String {
        guard settings.sight != .off else {
            throw FlightError.message("Choose Text or Vision to watch the screen.")
        }
        var scope = WatchScope()
        var lastWait: Request?
        for step in 0..<min(40, max(1, settings.maxSteps)) {
            if step > 0 {
                phase = .running("Watching the screen…")
                try await Task.sleep(for: .milliseconds(850))
            }
            try await authorize(settings)
            let frame = try await scene(settings.sight)
            try scope.check(frame)
            let request = try Planner.watch(condition, scene: frame)
            // A wait is about the evidence just checked. Sample again, but
            // spend another prediction only when the model input changes.
            if let lastWait, lastWait.prompt.utf8.elementsEqual(request.prompt.utf8),
                lastWait.jpeg == request.jpeg
            {
                continue
            }
            let reply = try await predict(request, settings: settings)
            do {
                if let result = try Planner.watchResult(reply) { return result }
            } catch {
                failedModel = .planner
                throw error
            }
            lastWait = request
        }
        throw FlightError.message("Stopped watching at the step limit without seeing the change.")
    }

    private func needsSingleUse(_ action: Action) -> Bool {
        switch action {
        case .type, .open, .click, .drag: true
        default: false
        }
    }
    private func locate(_ command: Command, goal: String, settings: Settings, previous: Highlight?) async throws
        -> String?
    {
        let query: String
        let kind: Mark.Kind?
        let watch: Bool
        switch command {
        case .clickPrevious:
            guard let previous, .now < previous.expires else {
                throw FlightError.message("Name the button to click, or ask me to point to it first.")
            }
            query = previous.label
            kind = nil
            watch = false
        case .watch(let s):
            query = s
            kind = .circle
            watch = true
        case .locate(let s, let k):
            query = s
            kind = k
            watch = false
        default:
            let text = LabelMap(try await scene(.text).text).entries.map(\.text).joined(separator: "\n")
            return text.isEmpty ? "No readable text found." : String(text.prefix(8000))
        }
        let deadline = ContinuousClock.now + .seconds(30)
        var scope = WatchScope()
        let literal = watch ? nil : previous?.label ?? Command.quotedTitle(query)
        if !watch, literal == nil, query.contains(where: { Command.titleQuotes[$0] != nil }) {
            throw FlightError.message("Quote just one complete label, such as “Save As”.")
        }
        let title = literal ?? query
        repeat {
            let frame = try await scene(.text)
            if let previous, !previous.scope.matches(frame) || .now >= previous.expires {
                throw FlightError.message("The target changed. Point to the label again before clicking.")
            }
            if watch { try scope.check(frame) }
            let labels = LabelMap(frame.text)
            var matches =
                literal.map { text in labels.entries.filter { $0.text == text } }
                ?? labels.matches(query, exact: watch || kind == nil)
            if matches.isEmpty, kind == .pointer, literal == nil {
                matches = labels.guideCaptions(for: query, in: goal)
            }
            if matches.count > 1 {
                throw FlightError.message("Several matches for “\(title)”. Give me a more specific label.")
            }
            if let match = matches.first {
                let p = match.center
                // OCR lines with the same normalized center cannot be targeted separately.
                if !watch, labels.entries.contains(where: { $0.center == p && $0.text != match.text }) {
                    throw FlightError.message("Labels overlap at “\(title)”. Separate them and try again.")
                }
                let a: Action
                if let kind {
                    let delta = min(165, max(34, match.text.count * 5))
                    if kind == .pointer {
                        a = .mark(Mark(kind, at: p, text: match.text))
                    } else {
                        a = .mark(
                            Mark(
                                kind, at: Point(max(0, p.x - delta), max(0, p.y - 23)),
                                to: Point(min(1000, p.x + delta), min(1000, p.y + 23))))
                    }
                } else {
                    a = .click(p, count: 1, right: false)
                }
                try await perform(
                    a, goal, frame, settings, direct: true, clickLabel: kind == nil ? match.text : nil)
                if kind != nil, !watch, !frame.secure, match.text.utf8.count <= 256 {
                    try Task.checkCancellation()
                    highlight = Highlight(
                        label: match.text, scope: VoiceTarget(pid: frame.pid, displayID: frame.displayID),
                        expires: .now + .seconds(60))
                }
                return kind == nil ? "Clicked “\(match.text)”." : "Found “\(match.text)”."
            }
            if !watch {
                if kind != nil && literal == nil { return nil }
                break
            }
            phase = .running("Watching for “\(query)”…")
            try await Task.sleep(for: .milliseconds(450))
        } while .now < deadline
        throw FlightError.message("Couldn’t find “\(title)” on this display.")
    }
    private func perform(
        _ action: Action, _ goal: String, _ frame: Observation, _ settings: Settings, direct: Bool,
        live: Bool = false, clickLabel: String? = nil, followedBySearchText: Bool = false,
        form: FormEntry? = nil
    ) async throws {
        try Task.checkCancellation()
        try action.validate()
        var decision = Policy.decision(action, mode: settings.mode, direct: direct)
        if decision == .block { throw Self.guideOnly }
        func checkDestination(afterWait: Bool) throws {
            if let form {
                try computer.checkFormField(
                    form.label, characters: action == .key("tab") ? form.value.utf16.count : 0, on: frame)
            } else if case .type = action {
                try computer.checkTypingTarget(on: frame)
            } else if followedBySearchText {
                try computer.checkFindOrigin(on: frame, afterWait: afterWait)
            }
        }
        try checkDestination(afterWait: false)
        if action.controlsMac && settings.classifier {
            let review = Planner.classification(
                goal: goal, action: action, app: frame.app, rules: settings.rules)
            let reply = try await predict(review, settings: settings, liveReview: live) {
                try checkDestination(afterWait: true)
            }
            guard let result = try? Planner.verdict(reply) else {
                failedModel = .classifier
                throw FlightError.message("The classifier returned an invalid verdict.")
            }
            guard result != .block else {
                throw FlightError.message("The classifier didn’t approve this step.")
            }
            if result == .review && settings.mode != .fullAccess { decision = .review }
            if decision == .review || settings.mode == .fullAccess {
                try checkDestination(afterWait: true)
            }
        }
        if decision == .review {
            let label =
                clickLabel ?? action.target.map { String(computer.label(at: $0, in: frame).prefix(80)) } ?? ""
            let target = form.map { " · \($0.label)" } ?? (label.isEmpty ? "" : " near “\(label)”")
            try await requestApproval(
                Approval(
                    "Review · \(action.reviewDestination ?? frame.app)", action.summary + target,
                    point: action.target, displayID: frame.displayID))
        }
        try Task.checkCancellation()
        if action.controlsMac { yieldFocus() }
        try Task.checkCancellation()
        if form != nil { try checkDestination(afterWait: true) }
        phase = .running(String(action.summary.prefix(100)))
        try Task.checkCancellation()
        // The checker may disappear while the shortcut is under review.
        // Don't open Find if checking its text is already impossible.
        if followedBySearchText && settings.classifier {
            try model.validate(review: true)
            try Task.checkCancellation()
        }
        if action.controlsMac { inputStarted = true }
        if case .sketch(let marks, _) = action {
            for mark in marks {
                try Task.checkCancellation()
                try await computer.perform(.mark(mark), on: frame, pace: settings.pace)
            }
        } else {
            try await computer.perform(action, on: frame, pace: settings.pace)
        }
        try Task.checkCancellation()
        if live {
            // Live input and results never enter a future planner request.
        } else if case .named = action {
            remember("Performed: Named control")
        } else if case .type = action {
            remember("Performed: Typed text")
        } else {
            remember("Performed: \(action.summary)")
        }
        onAction(action)
    }
}
