import AppKit
import Desktop
import Observation
import Providers
import Voice

import enum Flight.Action
import struct Flight.Approval
import struct Flight.BrowserVisit
import enum Flight.Command
import struct Flight.EarlierLabels
import enum Flight.Phase
import class Flight.Runner
import struct Flight.Settings
import class Flight.VoiceGuide
import struct Flight.VoiceTarget

enum Page: String, CaseIterable, Identifiable {
    case start = "Start"
    case practice = "Practice"
    case live = "Live"
    case models = "Models"
    case control = "Controls"
    case access = "Access"
    case journal = "Session"
    var id: Self { self }
    var symbol: String {
        switch self {
        case .start: "water.waves"
        case .practice: "scope"
        case .live: "waveform.and.mic"
        case .models: "cpu"
        case .control: "slider.horizontal.3"
        case .access: "hand.raised"
        case .journal: "clock.arrow.circlepath"
        }
    }
}

@MainActor @Observable final class AppModel {
    let desktop = MacDesktop()
    let voice = VoiceController()
    let inference = Inference()
    @ObservationIgnored lazy var runner = Runner(computer: desktop, model: inference)
    var preferences: Preferences {
        didSet {
            let routingChanged =
                oldValue.planner != preferences.planner || oldValue.classifier != preferences.classifier
                || oldValue.useClassifier != preferences.useClassifier || oldValue.sight != preferences.sight
            if oldValue.mode != preferences.mode || routingChanged { withdrawEdit() }
            guard oldValue != preferences, !previewing else { return }
            if (live != nil || confirmingLive) && oldValue.dock == preferences.dock { stop() }
            if !preferences.canSampleSpeech { guide.finish() }
            if routingChanged {
                keepDraftForSettings()
                resetSession()
            } else if runner.phase.active && oldValue.dock == preferences.dock {
                stop()
            }
            preferences.save()
            if oldValue.shortcut != preferences.shortcut { bindHotkey() }
            if oldValue.dock != preferences.dock { position() }
        }
    }
    let previewing: Bool
    var page = Page.start
    var showActionChecks = false
    var preparingLaunch = false
    // AppKit undoes the text, not the launch picker's exact-title requirement.
    // Keep only the editor identity so a cleared title needn't be stored twice.
    @ObservationIgnored private var clearedLaunchEditor: UUID?
    func restoringField(_ text: String) {
        guard live == nil, draft.isEmpty, !text.isEmpty, clearedLaunchEditor == draftID else { return }
        preparingLaunch = true
    }
    // Live and ordinary commands share a field but send to different places.
    // Keep unsent text in memory with the destination that owned the edit.
    private var commandDraft = ""
    private var liveDrafts: [LiveEngine: String] = [:]
    private(set) var draftID = UUID()
    var editingTypedText = false {
        didSet { if editingTypedText != oldValue { draftID = UUID() } }
    }
    var draft: String {
        get {
            guard let live else { return commandDraft }
            return liveDrafts[live.engine] ?? ""
        }
        set {
            if let live {
                liveDrafts[live.engine] = newValue
            } else {
                commandDraft = newValue
                // A prefix may disappear temporarily during editing or composition.
                if newValue.isEmpty {
                    if preparingLaunch { clearedLaunchEditor = draftID }
                    preparingLaunch = false
                    editingTypedText = false
                }
            }
            previewTask?.cancel()
            previewTask = nil
            preview = nil
        }
    }
    var preview: DraftPreview?
    @ObservationIgnored var previewTask: Task<Void, Never>?
    @ObservationIgnored var hasMarkedText: () -> Bool = { false }
    var composing = false {
        // Hide all actions during composition but retain a starter's original text.
        didSet { if composing { requestPreview() } }
    }
    var transcript = ""
    var live: LiveSession? {
        didSet {
            guard oldValue !== live else { return }
            withdrawEdit()
            preview = nil
            composing = false
            draftID = UUID()
        }
    }
    var confirmingLive = false {
        didSet { if confirmingLive { withdrawEdit() } }
    }
    var liveInstalled = LiveAssets.current.installed
    var liveDownload: Task<Void, Never>?
    var liveFraction = 0.0
    var liveInstallStatus = ""
    var micCheck: Task<Void, Never>?
    var checkStatus = ""
    var listening = false {
        didSet { if listening { withdrawEdit() } }
    }
    var sampling = false
    @ObservationIgnored private lazy var guide = VoiceGuide(computer: desktop)
    @ObservationIgnored private var interruptedType = false
    @ObservationIgnored private var heardCorrection = false
    @ObservationIgnored private var typingTarget: VoiceTarget?
    @ObservationIgnored private var speechTarget: VoiceTarget?
    @ObservationIgnored lazy var currentTarget: () -> VoiceTarget? = { [weak self] in
        self?.desktop.commandTarget()
    }
    var starting = false {
        didSet { if starting { withdrawEdit() } }
    }
    var volume = 0.0
    var history: [String] = []
    var calls = 0
    var tokens = 0
    var phase = Phase.idle {
        didSet { if phase.active || phase == .paused { withdrawEdit() } }
    }
    var focusID = 0
    var hotkeyIssue = ""
    static let missingWhisper = "Choose or install a Whisper model in Controls first."
    static let missingTarget =
        "Select the field first, or name the browser for a form, e.g. “In Safari, fill City with Bath.”"
    var voiceIssue = ""
    var lastRequest = ""
    enum RequestOrigin { case typed, launchStarter, spoken }
    @ObservationIgnored private(set) var lastOrigin = RequestOrigin.typed
    var canResume = false
    var budgetNotice = ""
    @ObservationIgnored private var budgetTimer: Task<Void, Never>?
    var pendingBudget: Approval? {
        if case .approval(let request) = phase, request.kind == .budget { return request }
        return nil
    }
    // Return continues a budget review even when the bar contains a newer draft.
    func approvalDetail(_ request: Approval) -> String {
        guard live == nil, !confirmingLive, pendingBudget?.id == request.id else { return request.detail }
        let pending: String
        switch Command.parse(runner.lastGoal) {
        case .act(.type(let text)): pending = "Type “\(text)”"
        case .find(let text): pending = "Find “\(text)”"
        case .act(.open(let name)): pending = "Open “\(name)”"
        case .act(.visit(let visit)): pending = Action.visit(visit).summary
        default: return request.detail
        }
        return "\(request.detail)\nCancel keeps your draft.\nPending · \(pending)"
    }

    var modelStatus = ""
    var pulling = false
    var pullFraction: Double?
    var installed = Runtime.installed
    var speechInstalled = SpeechWeights.installed
    var speechDownload: Task<Void, Never>?
    var speechInstallIssue = ""
    var modelList: [String] = []
    var modelsRoute: Route?
    private var managedModels: [String]?

    // A different account can replace the displayed list without changing local installations.
    func updateModels(_ names: [String], for route: Route?) {
        if route?.connection == .managed {
            managedModels = nil
        } else if modelsRoute?.connection == .managed, modelsRoute?.url == Runtime.base {
            managedModels = modelList
        }
        modelsRoute = route
        modelList = names
    }

    func listedModels(for route: Route) -> [String]? {
        if modelsRoute?.connection == route.connection, modelsRoute?.url == route.url { return modelList }
        return route.connection == .managed && route.url == Runtime.base ? managedModels : nil
    }

    // A completed operation is evidence about one ID, even if the next listing fails.
    // Only a full listing can populate the picker and enable removal.
    func recordManagedModel(_ check: ModelChecks.Check, present: Bool) {
        let route = check.route
        guard route.connection == .managed, inference.modelChecks.accepts(check, for: route),
            let id = try? route.validatedModelID(), var names = listedModels(for: route),
            names.contains(id) != present
        else { return }
        if present { names.append(id) } else { names.removeAll { $0 == id } }
        if modelsRoute?.connection == .managed {
            modelsRoute = nil
            modelList.removeAll()
        }
        managedModels = names
    }

    @ObservationIgnored var openSettings: (Page) -> Void = { _ in }
    @ObservationIgnored var openPanel: () -> Void = {}
    @ObservationIgnored var hidePanel: () -> Void = {}
    @ObservationIgnored var bindHotkey: () -> Void = {}
    @ObservationIgnored var position: () -> Void = {}
    @ObservationIgnored var focus: () -> Void = {}
    @ObservationIgnored var resize: (CGFloat) -> Void = { _ in }
    @ObservationIgnored var activityChanged: () -> Void = {}
    @ObservationIgnored private var installTask: Task<Void, Never>?
    private enum SpeechTurn { case idle, active, superseded }
    @ObservationIgnored private var speechTurn = SpeechTurn.idle
    @ObservationIgnored private var pendingSpeechReset: UUID?
    @ObservationIgnored private var earlyTask: Task<Void, Never>?
    private var earlyPhrase = ""
    private var lastEscape: TimeInterval = -.infinity
    private var priorActive = false
    private var monitoring = false

    init(preview: Bool = false) {
        previewing = preview
        preferences = preview ? Preferences() : Preferences.load()
        guide.onActivity = { [weak self] in self?.sampling = $0 }
        runner.onPhase = { [weak self] in self?.changed($0) }
        runner.isModelRefusal = ModelClient.isRefusal
        inference.needsSetup = { [weak self] in self?.needsSetup($0) ?? true }
        desktop.onTakeover = { [weak self] in self?.runner.pause() }
        desktop.onEscape = { [weak self] in self?.escape() }
        voice.onEvent = { [weak self] event in self?.onVoice(event) }
    }

    private func refreshMonitor() {
        let active = phase.active || listening || live != nil || phase == .paused
        guard monitoring != active else { return }
        monitoring = active
        desktop.monitor(active)
    }

    private func changed(_ value: Phase) {
        phase = value
        switch value {
        case .done: live?.finishStep("Step delivered. Check the next image for its effect.")
        case .failed, .paused: live?.finishStep("Step did not complete. Do not repeat it.")
        default: break
        }
        history = runner.history
        canResume = runner.canResume
        updateBudget(from: calls, to: runner.calls)
        calls = runner.calls
        tokens = runner.tokens
        refreshMonitor()
        if case .approval(let approval) = value {
            if approval.kind == .budget, listening || starting { mute() }
            desktop.preview(approval.point, displayID: approval.displayID)
            focus()
        } else {
            desktop.preview(nil, displayID: 0)
            if priorActive && !value.active {
                if listening || value == .paused {
                    desktop.monitor(false)
                    monitoring = false
                    refreshMonitor()
                }
                // After an edit, the user should be able to continue typing in the same field.
                if preferences.keepFocus, case .done = value, !runner.inputStarted { focus() }
            }
        }
        priorActive = value.active
        activityChanged()
    }

    private func updateBudget(from previous: Int, to current: Int) {
        let total = max(1, preferences.maxCalls)
        let proportion = current * 10 / total
        if current == 0 || proportion == 5 {
            budgetTimer?.cancel()
            budgetNotice = ""
            return
        }
        guard proportion > previous * 10 / total else { return }
        budgetTimer?.cancel()
        budgetNotice = "\(current)/\(total) requests"
        budgetTimer = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(20)) } catch { return }
            self?.budgetNotice = ""
        }
    }

    private func isStop(_ text: String) -> Bool {
        Command.isStopPhrase(text) || ((confirmingLive || live != nil) && LiveSession.stopPhrase(text))
    }

    enum Starter: String, Sendable {
        case safari = "Open Safari"
        case open = "Open app"
        case type = "Type text"
        case find = "Find in app"
        case scroll = "Scroll down"
        case scrollUp = "Scroll up"
        case read = "Read screen"
        case point = "Point to"
        case calculate = "17 × 19"
        case help = "Help"

        static let initial: [Self] = [.safari, .type, .find]

        var takesInput: Bool { self == .open || self == .type || self == .find || self == .point }

        /// The visible prefix outlives Undo when the panel is closed and reopened.
        static func incomplete(_ trimmed: String) -> Self? {
            guard trimmed.utf8.prefix(11).count < 11 else { return nil }
            switch trimmed.lowercased() {
            case "launch": return .open
            case "type", "type:": return .type
            case "search for", "find:": return .find
            case "point to": return .point
            default: return nil
            }
        }

        var draft: String {
            switch self {
            // "Open Find" is a shortcut. "Launch Find" always means an app,
            // even if stopping the previous task has withdrawn Undo.
            case .open: "Launch "
            case .point: "Point to "
            case .type: "Type "
            case .find: "Find: "
            default: rawValue
            }
        }

        var shortTitle: String {
            switch self {
            case .open: "Open"
            case .type: "Type"
            case .find: "Find"
            case .point: "Point"
            case .scroll: "Scroll ↓"
            case .scrollUp: "Scroll ↑"
            case .read: "Read"
            default: rawValue
            }
        }
        var icon: String {
            switch self {
            case .safari: "safari"
            case .open: "macwindow"
            case .point: "cursorarrow"
            case .type: "keyboard"
            case .find: "magnifyingglass"
            case .scroll: "arrow.down"
            case .scrollUp: "arrow.up"
            case .read: "text.viewfinder"
            case .calculate: "multiply"
            case .help: "questionmark.circle"
            }
        }
    }

    func prepare(_ example: Starter) {
        guard draft.isEmpty, ordinaryBar, preferences.mode != .guide else { return }
        runner.stop()
        draft = example.draft
        preview = .read(draft, mode: preferences.mode, suggest: false)
        focus()
    }

    /// A lost editor callback must never dispatch the discarded request.
    /// Restore the visible draft for a fresh submission. Stop still cancels immediately.
    func reconcileField(_ visible: String) {
        if !textOnlyEditor && isStop(visible) {
            draft = ""
            stop()
            return
        }
        guard !composing && !hasMarkedText() else { return }
        restoringField(visible)
        editField(visible)
        focus()
    }

    var canSubmitDraft: Bool {
        if textOnlyEditor && typingIssue != nil { return false }
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return false }
        if composing || hasMarkedText() { return isStop(text) }
        if live == nil && (Starter.incomplete(text) != nil || needsExactTitle) { return false }
        return (!confirmingLive && live?.listening != false) || isStop(draft)
    }

    func submitDraft() {
        guard let pendingBudget else {
            if canSubmitDraft { submit() }
            return
        }
        if isStop(draft) {
            draft = ""
            stop()
            return
        }
        guard !composing && !hasMarkedText() else { return }
        runner.approve(pendingBudget)
    }

    private var commandSettings: Settings {
        var settings = preferences.settings
        settings.allowLabelFallback = !needsSetup(preferences.planner)
        return settings
    }

    // Queued callbacks cannot replace typed input or an explicit Resume. Stop still wins.
    private func supersedeSpeech() {
        discardSpeech()
        speechTurn = .superseded
        pendingSpeechReset = voice.resetTurn()
    }

    func resume() {
        if interruptedType && runner.canResume { supersedeSpeech() }
        guide.finish()
        inference.config = preferences
        runner.resume(settings: commandSettings)
    }

    func browserFollowUp(_ input: String) -> String? {
        guard live == nil, !textOnlyEditor, !preparingLaunch, case .done = runner.phase,
            runner.inputStarted, input.utf8.prefix(321).count <= 320
        else { return nil }
        return BrowserVisit.followUp(input, after: runner.lastGoal)
    }

    func submit(_ input: String? = nil, earlier: EarlierLabels? = nil, correctingType: Bool = false) {
        let original = input ?? draft
        let text = original.trimmingCharacters(in: .whitespacesAndNewlines)
        let goal = browserFollowUp(text) ?? text
        guard !goal.isEmpty else { return }
        // Stop must also cancel a pending grant or a model that is still loading.
        if isStop(goal) {
            if input == nil { draft = "" }
            stop()
            return
        }
        guard !confirmingLive else { return }
        if let live {
            guard live.listening, input != nil || canSubmitDraft else { return }
            guard goal.utf8.count <= 8000 else {
                voiceIssue = "Shorten your request to 8,000 bytes."
                return
            }
            if input == nil { draft = "" }
            live.submit(goal)
            return
        }
        guard input != nil || canSubmitDraft else { return }
        let command = Command.parse(goal)
        if input == nil, speechTurn != .active, offerLocalEdit(for: command) {
            // Return can resign the editor. Keep the original available for selection.
            focus()
            return
        }
        guide.finish()
        lastOrigin =
            input != nil
            ? .spoken
            : (preparingLaunch && Command.literalLaunchTitle(in: goal) != nil ? .launchStarter : .typed)
        let correcting = input == nil && textOnlyEditor
        if input == nil {
            draft = ""
            if listening || speechTurn == .active { supersedeSpeech() }
        }
        // The runner gets the normalized command. Editing restores what was typed.
        lastRequest = lastOrigin == .spoken ? goal : original
        inference.config = preferences
        var target: VoiceTarget?
        if command.workflowBrowser != nil {
            if voiceIssue == Self.missingTarget { voiceIssue = "" }
        } else if command.needsKeyboardTarget && preferences.mode != .guide {
            target = currentTarget()
            // A final transcript can arrive without an onset. Preserve the app
            // and display of the interrupted Type even when speechTarget is nil.
            if correctingType, case .act(.type) = command, typingTarget != target {
                runner.stop()
                if draft.isEmpty { draft = lastRequest }
                voiceIssue = "The app or display changed. Select the field and check the text again."
                return
            }
            guard target != nil else {
                runner.stop()
                if draft.isEmpty {
                    draft = lastRequest
                    editingTypedText = correcting
                }
                voiceIssue = Self.missingTarget
                return
            }
            if voiceIssue == Self.missingTarget { voiceIssue = "" }
        }
        typingTarget = target
        runner.submit(
            goal, settings: commandSettings, earlier: preferences.canSampleSpeech ? earlier : nil,
            expectedTarget: target)
    }

    func restoreDraft() {
        stop()
        if draft.isEmpty {
            editDraft(lastRequest)
            preparingLaunch = lastOrigin == .launchStarter
        }
        focus()
    }

    func tryExample(_ example: String) {
        editDraft(example)
        openPanel()
    }

    func stop() {
        withdrawEdit()
        confirmingLive = false
        live?.end()
        micCheck?.cancel()
        mute()
        runner.stop()
    }
    func reset() {
        commandDraft = ""
        liveDrafts.removeAll()
        preparingLaunch = false
        editingTypedText = false
        resetSession()
    }
    /// Changes to routing or accounts clear session grants but keep the draft
    /// and its exact-title requirement. Only a new session clears both.
    func resetSession() {
        draftID = UUID()
        stop()
        runner.reset()
        typingTarget = nil
        lastRequest = ""
        lastOrigin = .typed
        changed(.idle)
        preview = .read(draft, mode: preferences.mode, suggest: false)
    }
    func escape() {
        let now = ProcessInfo.processInfo.systemUptime
        if now - lastEscape <= 1 {
            lastEscape = -.infinity
            stop()
        } else {
            lastEscape = now
        }
    }
    func toggleVoice() {
        if let live {
            live.toggleMicrophone()
            return
        }
        if confirmingLive {
            stop()
            return
        }
        if let pendingBudget { runner.approve(pendingBudget) }
        if listening || starting {
            mute()
            return
        }
        voiceIssue = ""
        starting = true
        switch preferences.voiceEngine {
        case .apple: voice.start(locale: Locale(identifier: preferences.locale))
        case .whisper:
            let model = preferences.speechModel ?? SpeechWeights.base
            guard let executable = SpeechWeights.executable,
                FileManager.default.isReadableFile(atPath: model.path)
            else {
                starting = false
                voiceIssue = Self.missingWhisper
                return
            }
            voice.startWhisper(
                executable: executable, model: model, previews: preferences.whisperPreviews,
                isStopPhrase: Command.isStopPhrase)
        }
    }

    private static let repeatType =
        "Nothing sent. Say Type with the new text, enter Type: in the bar, or repeat your new request."

    // Classifier, consent and review can all be interrupted before a direct Type starts.
    // A planner-proposed typing step or a completed edit has no such context.
    private var pendingDirectType: Bool {
        guard live == nil, !confirmingLive, preferences.mode != .guide, !runner.inputStarted else {
            return false
        }
        switch runner.phase {
        case .running, .paused: break
        case .approval(let request) where request.kind != .budget: break
        default: return false
        }
        guard case .act(.type) = Command.parse(runner.lastGoal) else { return false }
        return true
    }

    // A retracted prefix can veto an effect. It never supplies text or permission.
    private func lostTypeContext(_ value: String) -> Bool {
        guard interruptedType else { return false }
        if heardCorrection { return true }
        guard !transcript.isEmpty else { return false }
        switch Command.parse(transcript) {
        case .act(.type): return true
        case .model:
            if Command.literalLaunchTitle(in: transcript) == "" { return false }
            return !value.lowercased().hasPrefix(transcript.lowercased())
        default: return false
        }
    }

    private static func needsRepeat(_ command: Command, heardCorrection: Bool) -> Bool {
        switch command {
        case .act(.type): false
        case .model: true
        default: heardCorrection
        }
    }

    private func beginSpeech() {
        let correcting = interruptedType || pendingDirectType
        let conflict = heardCorrection
        discardSpeech()
        interruptedType = correcting
        heardCorrection = conflict
        speechTurn = .active
        runner.pause(forSpeech: true)
        speechTarget = currentTarget()
        if let speechTarget, listening, preferences.canSampleSpeech, !phase.active {
            guide.start(at: speechTarget)
        }
    }

    private func discardSpeech() {
        if voiceIssue == Self.repeatType { voiceIssue = "" }
        pendingSpeechReset = nil
        speechTurn = .idle
        guide.finish()
        speechTarget = nil
        interruptedType = false
        heardCorrection = false
        earlyTask?.cancel()
        earlyPhrase = ""
        transcript = ""
    }
    func mute() {
        discardSpeech()
        voice.stop()
        volume = 0
        starting = false
        listening = false
        refreshMonitor()
    }
    func onVoice(_ event: VoiceEvent) {
        switch event {
        case .listening(let isOn):
            listening = isOn
            starting = false
            if !isOn {
                discardSpeech()
                volume = 0
            }
            refreshMonitor()
            activityChanged()
        case .turnReset(let id):
            if pendingSpeechReset == id { discardSpeech() }
        case .speechBegan:
            withdrawEdit()
            guard pendingSpeechReset == nil else { return }
            beginSpeech()
        case .discarded:
            if pendingSpeechReset == nil { discardSpeech() }
        case .level(let level): volume = level
        case .failure(let problem): voiceIssue = problem
        case .partial(let value):
            withdrawEdit()
            if Command.isStopPhrase(value) {
                stop()
                return
            }
            guard speechTurn != .superseded else { return }
            if speechTurn == .idle, !value.isEmpty, pendingDirectType { beginSpeech() }
            speechTurn = .active
            heardCorrection = lostTypeContext(value)
            transcript = value
            if phase.active && earlyPhrase.isEmpty { runner.pause() }
            earlyTask?.cancel()
            guard !interruptedType, preferences.voiceEngine == .apple, preferences.early, earlyPhrase.isEmpty
            else { return }
            if Self.canStartEarly(value) {
                earlyTask = Task { [weak self] in
                    try? await Task.sleep(for: .milliseconds(350))
                    guard !Task.isCancelled, let self, listening, transcript == value else { return }
                    guard speechTarget == currentTarget() else { return }
                    earlyPhrase = value
                    submit(value)
                }
            }
        case .final(let value):
            if Command.isStopPhrase(value) {
                stop()
                return
            }
            guard pendingSpeechReset == nil, speechTurn != .superseded else { return }
            let first = earlyPhrase
            let earlier = guide.finish()
            let origin = speechTarget
            let correcting = interruptedType || pendingDirectType
            let conflict = lostTypeContext(value)
            let stale = interruptedType && runner.phase != .paused
            discardSpeech()
            guard !stale else { return }
            let request = Self.finalInstruction(value, prefix: first, phase: phase)
            if correcting, live == nil, !confirmingLive, preferences.mode != .guide,
                Self.needsRepeat(Command.parse(request), heardCorrection: conflict)
            {
                // Never send an ambiguous edit or act on a dropped dictation prefix.
                runner.stop()
                voiceIssue = Self.repeatType
                return
            }
            if !first.isEmpty && Command.parse(value) == Command.parse(first) { return }
            var launched = false
            if case .act(.open) = Command.parse(first), case .done = phase { launched = true }
            if let origin, !launched, origin != currentTarget() {
                if correcting { runner.stop() }
                if draft.isEmpty { draft = correcting ? request : value }
                voiceIssue =
                    "The app or display changed while you spoke. Check your draft or repeat the request."
                return
            }
            submit(request, earlier: earlier, correctingType: correcting)
        }
    }

    static func finalInstruction(_ text: String, prefix: String, phase: Phase) -> String {
        // Never drop an early app launch unless the desktop confirmed completion.
        var request = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if case .act(.visit) = Command.parse(request) { return request }
        if case .done = phase, !prefix.isEmpty,
            request.lowercased().hasPrefix(prefix.lowercased() + " and ")
        {
            request = String(request.dropFirst(prefix.count + 5))
        }
        // Whisper can hear "type" as "typed". This is still only a proposal,
        // subject to the normal target check, classifier and explicit review.
        if request.lowercased().hasPrefix("typed ") { request = "Type " + request.dropFirst(6) }
        // Retain “the word” when the transcript explicitly contains the Type: delimiter.
        switch Command.parse(request) {
        case .act(.type(let body))
        where !request.lowercased().contains("type:") && body.lowercased().hasPrefix("the word "):
            let word = body.dropFirst(9).trimmingCharacters(in: CharacterSet(charactersIn: "“”\".?!"))
            if !word.isEmpty && word.allSatisfy({ $0.isLetter || $0.isNumber }) {
                return "Type " + word
            }
        case .find where request.hasSuffix("."): request.removeLast()
        default: break
        }
        return request
    }

    /// Never click, type or approve from a recognition hypothesis.
    static func canStartEarly(_ value: String) -> Bool {
        switch Command.parse(value) {
        case .act(.open(let name)):
            ["notes", "calculator", "safari", "finder", "preview", "calendar", "textedit"].contains(
                name.lowercased())
        case .act(.clear): true
        default: false
        }
    }

    func installSpeech(
        using installer: @escaping @Sendable () async throws -> Void = { try await SpeechWeights.install() }
    ) {
        guard speechDownload == nil, !speechInstalled else { return }
        speechInstallIssue = ""
        speechDownload = Task {
            defer { speechDownload = nil }
            do {
                try await installer()
                speechInstalled = true
            } catch { if !Task.isCancelled { speechInstallIssue = error.localizedDescription } }
        }
    }

    func cancelModelInstall() { installTask?.cancel() }
    func cancelInstall() {
        liveDownload?.cancel()
        speechDownload?.cancel()
        installTask?.cancel()
    }
    func install(_ route: Route) {
        guard !pulling else { return }
        let checks = inference.modelChecks
        let check = checks.begin(route)
        pulling = true
        pullFraction = nil
        modelStatus = "Preparing \(route.title)…"
        installTask = Task {
            defer {
                pulling = false
                pullFraction = nil
                installTask = nil
            }
            do {
                let model = try route.validatedModelID()
                if route.connection == .managed && !Runtime.installed {
                    modelStatus = "Downloading and verifying Ollama…"
                    try await inference.runtime.install()
                    installed = Runtime.installed
                }
                try Task.checkCancellation()
                let client = try await route.client(inference.runtime)
                modelStatus = "Downloading \(route.model)…"
                try await client.pull(model: model) { [self] update in
                    Task { @MainActor in
                        guard self.pulling else { return }
                        self.pullFraction = update.fraction
                        self.modelStatus = "Installing \(route.model)  ·  \(update.status)"
                    }
                }
                recordManagedModel(check, present: true)
                guard let models = try? await client.models(), checks.accepts(check, for: route) else {
                    modelStatus = "Download finished. Use Refresh to check the model list."
                    return
                }
                updateModels(models, for: route)
                if route.connection != .managed || models.contains(model) {
                    modelStatus = "\(route.model) is ready on this Mac."
                } else {
                    modelStatus = "Download finished. Select a listed model ID or use Refresh."
                }
            } catch { modelStatus = Task.isCancelled ? "Download cancelled." : error.localizedDescription }
        }
    }
}
