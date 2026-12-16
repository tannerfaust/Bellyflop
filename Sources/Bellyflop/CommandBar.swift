import Flight
import Foundation

/// A button belongs to one edit of the field. Deleting and retyping the same
/// words must not make an old button valid again.
struct DraftEdit: Identifiable, Equatable, Sendable {
    let id = UUID()
    let text: String
    var undo = false
    var starter: AppModel.Starter?
    var shortcut = 0
    var restoreExactTitle = false

    /// Only filling a field continues a starter. Never revive an old button
    /// after text changes or an input method commits marked text.
    func continuingUndo(for draft: String) -> DraftEdit? {
        guard undo, let starter, starter.takesInput else { return nil }
        let legacyFind = starter == .find && draft.hasPrefix("Search for ")
        guard draft.hasPrefix(starter.draft) || legacyFind else { return nil }
        return DraftEdit(text: text, undo: true, starter: starter, restoreExactTitle: restoreExactTitle)
    }
}

struct DraftPreview: Sendable {
    /// Undo can be ready while the edited field is still being parsed.
    let command: Command?
    var edit: DraftEdit?
    /// After Return on an unavailable planner, explain what the edit would do.
    var alternative: Command?
    var choices: [DraftEdit] = []

    /// No model, editor, credentials, screenshots or application lookups.
    /// Keep the grammar on the same trimmed input that submit() will use.
    static func read(_ input: String, mode: Mode, suggest: Bool) -> Self? {
        guard !input.isEmpty, input.utf8.prefix(8001).count <= 8000 else { return nil }
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        let command = Command.parse(text)
        var result = Self(command: command)
        guard suggest, command == .model, input.utf8.count <= 160,
            let replacement = Command.suggestion(for: input),
            replacement.utf8.count <= 160
        else { return result }
        let candidate = Command.parse(replacement)
        guard candidate != .model, candidate != .stop,
            mode != .guide || !candidate.controlsApp
        else { return result }
        result.edit = DraftEdit(text: replacement)
        return result
    }
}

extension Command {
    fileprivate var controlsApp: Bool {
        switch self {
        case .act(let action): action.controlsMac
        case .find, .fill, .workflow, .locate(_, nil), .clickPrevious: true
        default: false
        }
    }
    fileprivate var needsScreen: Bool {
        switch self {
        case .watch, .watchUntil, .locate, .read, .clickPrevious: true
        default: false
        }
    }
}

struct BarHint: Equatable {
    enum Recovery: String {
        case review = "Switch to Review"
        case access = "Screen settings"
        case permissions = "Open Access"
        case models = "Models"
        case classifier = "Set up checks"
    }

    let text: String
    var recovery: Recovery?
    var findChecker: String?
    var actionChecker: String?
    var checker: String? { findChecker ?? actionChecker }
    var checkAnnouncement: String? { checker == nil ? nil : text }
}

/// Count operations, not consent prompts. Assist may open Find directly,
/// and a classifier can insert its own sharing or budget prompt.
struct FindReview: Identifiable {
    let id: UUID
    enum Step: Int {
        case shortcut = 1
        case text
    }
    let step: Step

    var position: String { "Find · \(step.rawValue) of 2" }
    var button: String { step == .shortcut ? "Allow Find shortcut" : "Allow typing in Find" }
    var announcement: String {
        let action = step == .shortcut ? "Review the shortcut." : "Review the search text."
        return "Find, step \(step.rawValue) of 2. " + action
    }
}

extension AppModel {
    var registeredShortcut: String? { hotkeyIssue.isEmpty ? preferences.shortcut.rawValue : nil }

    var findReview: FindReview? {
        guard case .approval(let request) = phase, request.kind == .action,
            live == nil, !confirmingLive, preferences.mode != .guide,
            case .find(let query) = Command.parse(lastRequest)
        else { return nil }
        if request.detail == Action.key("cmd+f").summary {
            return FindReview(id: request.id, step: .shortcut)
        }
        if request.detail == Action.type(query).summary {
            return FindReview(id: request.id, step: .text)
        }
        return nil
    }

    /// Only the user's own literal command can be brought back from review.
    /// The typed draft and any ongoing composition take precedence.
    private func typingDraft(for request: Approval) -> String? {
        guard request.kind == .action, case .approval(let current) = phase, current.id == request.id,
            ordinaryInput, lastOrigin == .typed, draft.isEmpty, !hasMarkedText(),
            case .act(.type(let text)) = Command.parse(lastRequest),
            current.detail.utf8.elementsEqual(Action.type(text).summary.utf8)
        else { return nil }
        let corrected = Self.typingPrefix + text
        guard case .act(.type(let parsed)) = Command.parse(corrected), parsed.utf8.elementsEqual(text.utf8)
        else { return nil }
        return corrected
    }

    func canEditTyping(_ request: Approval) -> Bool { typingDraft(for: request) != nil }

    func editTyping(_ request: Approval) {
        guard let text = typingDraft(for: request) else { return }
        stop()
        editDraft(text)
        editingTypedText = true
    }

    // Select All in a correction must never select the operation itself.
    private static let typingPrefix = "Type: "
    var textOnlyEditor: Bool { editingTypedText && live == nil }
    var fieldText: String {
        guard textOnlyEditor, draft.utf8.starts(with: Self.typingPrefix.utf8) else { return draft }
        return String(decoding: draft.utf8.dropFirst(Self.typingPrefix.utf8.count), as: UTF8.self)
    }

    func editField(_ value: String, restoring: Bool = false) {
        if restoring { restoringField(value) }
        editDraft(textOnlyEditor ? Self.typingPrefix + value : value)
    }

    var typingIssue: String? {
        guard textOnlyEditor else { return nil }
        guard draft.utf8.count <= 4000 + Self.typingPrefix.utf8.count else {
            return "Shorten the text to 4,000 bytes."
        }
        let text = fieldText
        if text.isEmpty { return "Enter the text to type." }
        guard (try? Action.type(text).validate()) != nil else { return "Type a single line of text." }
        guard case .act(.type(let parsed)) = Command.parse(draft), parsed.utf8.elementsEqual(text.utf8)
        else { return "Remove spaces at the start or end." }
        return nil
    }

    func showCommand(_ editor: UUID) {
        guard editor == draftID, textOnlyEditor, !composing, !hasMarkedText() else { return }
        let empty = fieldText.isEmpty
        editingTypedText = false
        if empty { editDraft("") }
        focus()
    }

    private var ordinaryInput: Bool {
        live == nil && !confirmingLive
            && !listening && !starting && transcript.isEmpty && voiceIssue.isEmpty && !composing
    }

    var ordinaryBar: Bool { !phase.active && phase != .paused && ordinaryInput }

    var offeredEdit: DraftEdit? {
        guard ordinaryBar, let edit = preview?.edit, !hasMarkedText() else { return nil }
        return edit
    }

    /// No default selection. In particular, Command-Return never picks a starter.
    var builtIns: [DraftEdit] {
        guard let choices = preview?.choices, !choices.isEmpty, ordinaryBar, !hasMarkedText(),
            needsSetup(preferences.planner)
        else { return [] }
        return choices
    }

    private var checksNeedSetup: Bool {
        preferences.mode != .guide && preferences.useClassifier && needsSetup(preferences.classifier)
    }

    /// Preserve the shortcut even if a different command is unavailable.
    private func starterChoices() -> [DraftEdit] {
        let guide = preferences.mode == .guide
        let order: [Starter] =
            guide
            ? [.read, .calculate, .help, .point]
            : [.open, .type, .find, .scroll, .read, .point, .scrollUp]
        let blocked = checksNeedSetup
        var choices: [DraftEdit] = []
        for (index, starter) in order.enumerated() {
            if starter == .read || starter == .point {
                if preferences.sight == .off { continue }
            } else if blocked {
                continue
            }
            choices.append(DraftEdit(text: starter.draft, starter: starter, shortcut: index + 1))
        }
        if choices.isEmpty { choices.append(DraftEdit(text: Starter.help.draft, starter: .help, shortcut: 8)) }
        return choices
    }

    var showsPreviousResult: Bool {
        switch phase {
        case .done, .failed: draft.isEmpty || !ordinaryBar
        default: true
        }
    }

    func withdrawEdit() {
        previewTask?.cancel()
        previewTask = nil
        if preview?.edit != nil {
            preview?.edit = nil
            preview?.alternative = nil
        }
        if preview?.choices.isEmpty == false { preview?.choices = [] }
    }

    /// Only the ordinary text field supplies candidates. Never classify a
    /// transcript, partial speech, Live input or a model reply here.
    func editDraft(_ text: String) {
        guard !draft.utf8.elementsEqual(text.utf8) else { return }
        if voiceIssue == Self.missingTarget { voiceIssue = "" }
        let previous = preview?.edit
        draft = text
        requestPreview(preserving: previous)
    }

    /// Closing the bar cancels pending work. When the user returns, restore
    /// the routing hint without reviving a withdrawn suggestion.
    func refreshBarHint() {
        guard ordinaryBar, !draft.isEmpty, preview?.command == nil, previewTask == nil else { return }
        requestPreview(suggest: false)
    }

    func requestPreview(suggest: Bool = true, preserving previous: DraftEdit? = nil) {
        let text = draft
        let undo = (previous ?? preview?.edit)?.continuingUndo(for: text)
        withdrawEdit()
        guard !text.isEmpty, text.utf8.prefix(8001).count <= 8000 else { return }
        if let undo { preview = DraftPreview(command: nil, edit: undo) }
        guard ordinaryBar, !hasMarkedText() else { return }
        let mode = preferences.mode
        previewTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(85)) } catch { return }
            guard !Task.isCancelled else { return }
            var value = await Self.analyzeDraft(text, mode: mode, suggest: suggest && undo == nil)
            guard !Task.isCancelled, let self, ordinaryBar, preferences.mode == mode,
                draft.utf8.elementsEqual(text.utf8)
            else { return }
            if let undo { value?.edit = undo }
            preview = value
            previewTask = nil
        }
    }

    nonisolated private static func analyzeDraft(_ text: String, mode: Mode, suggest: Bool) async
        -> DraftPreview?
    {
        .read(text, mode: mode, suggest: suggest)
    }

    /// Return and Send may arrive before the debounce finishes. Reuse a
    /// visible button, or compute the same bounded edit now. Never apply it.
    func offerLocalEdit(for command: Command) -> Bool {
        guard ordinaryInput, pendingBudget == nil else { return false }
        switch command {
        case .model, .watchUntil:
            guard needsSetup(preferences.planner) else { return false }
        default:
            guard command.controlsApp, checksNeedSetup else { return false }
        }
        // A typed correction supersedes the previous step even when the new
        // request stays in the bar and never reaches Runner.submit.
        if phase.active || phase == .paused { runner.stop() }
        if command.controlsApp || draft.utf8.count > 8000 || preview?.choices.isEmpty == false { return true }
        let prior = offeredEdit
        if let prior, !prior.undo {
            if preview?.alternative == nil {
                preview?.alternative = Command.parse(prior.text)
                preview?.choices = starterChoices()
            }
            return true
        }
        withdrawEdit()
        if command == .model, prior == nil, draft.utf8.count <= 160,
            var value = DraftPreview.read(draft, mode: preferences.mode, suggest: true), let edit = value.edit
        {
            value.alternative = Command.parse(edit.text)
            value.choices = starterChoices()
            preview = value
            return true
        }
        // An ambiguous Find phrase may still have an Undo back to the request.
        var choices = starterChoices()
        // Keep a compound search editable. This button only fills the bar.
        let input = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        if let index = choices.firstIndex(where: { $0.starter == .find }),
            input.lowercased().hasPrefix("search for ")
        {
            let query = String(input.dropFirst("search for ".count)).trimmingCharacters(in: .whitespaces)
            if (try? Action.type(query).validate()) != nil {
                choices[index] = DraftEdit(
                    text: Starter.find.draft + query, starter: .find, shortcut: choices[index].shortcut)
            }
        }
        preview = DraftPreview(command: command, edit: prior, choices: choices)
        return true
    }

    var localAlternative: Command? {
        guard let action = preview?.alternative, offeredEdit != nil, needsSetup(preferences.planner)
        else { return nil }
        return action
    }

    var editAnnouncement: String? {
        if !builtIns.isEmpty, localAlternative == nil { return draftHint?.text }
        if let edit = offeredEdit, edit.undo, let starter = edit.starter, draft == starter.draft {
            return (draftHint?.text ?? "") + " Command zero restores your request."
        }
        guard let edit = offeredEdit, !edit.undo else { return nil }
        let label: String
        switch Command.parse(edit.text) {
        case .act(.type): label = "Type"
        case .find: label = "Find"
        default: label = "“" + edit.text + "”"
        }
        if let action = localAlternative {
            return "Command Return fills the bar with \(label). " + commandHint(action).text
        }
        let original =
            needsSetup(preferences.planner)
            ? "Your original request needs AI." : "Return submits your original request."
        return "Command Return to edit \(label). " + original
    }

    /// Skip select-all and values that would lose characters in a one-line command.
    func selectedArgument(_ range: NSRange) -> String? {
        guard range.length > 0, range.length < draft.utf16.count,
            let bounds = Range(range, in: draft),
            bounds.lowerBound.samePosition(in: draft) != nil,
            bounds.upperBound.samePosition(in: draft) != nil
        else { return nil }
        let text = String(draft[bounds])
        guard text == text.trimmingCharacters(in: .whitespacesAndNewlines),
            text != draft.trimmingCharacters(in: .whitespacesAndNewlines),
            (try? Action.type(text).validate()) != nil
        else { return nil }
        return text
    }

    func applyEdit(_ edit: DraftEdit, selection: NSRange? = nil) {
        guard offeredEdit == edit || builtIns.contains(edit) else { return }
        let before = draft
        // Undo must restore the previous draft's title rule, even after a second edit.
        let wasPreparingLaunch = preparingLaunch
        if let selection {
            guard builtIns.contains(edit), let starter = edit.starter,
                let argument = selectedArgument(selection)
            else { return }
            let candidate = starter.draft + argument
            switch (starter, Command.parse(candidate)) {
            case (.type, .act(.type(let text))), (.find, .find(let text)):
                guard text.utf8.elementsEqual(argument.utf8) else { return }
            default: return
            }
            draft = candidate
        } else {
            draft = edit.text
        }
        preparingLaunch =
            edit.undo
            ? edit.restoreExactTitle
            : edit.starter == .open || Command.literalLaunchTitle(in: edit.text) != nil
        preview = .read(draft, mode: preferences.mode, suggest: false)
        if !edit.undo {
            preview?.edit = DraftEdit(
                text: before, undo: true, starter: edit.starter, restoreExactTitle: wasPreparingLaunch)
        } else if let command = preview?.command, edit.starter != nil || needsSetup(preferences.planner) {
            _ = offerLocalEdit(for: command)
        }
        focus()
    }

    func needsSetup(_ route: Route) -> Bool {
        guard let id = try? route.validatedModelID() else { return true }
        guard route.connection == .managed else { return false }
        guard installed else { return true }
        return listedModels(for: route)?.contains(id) == false
    }

    func barModelLabel(_ destinations: [String]) -> String {
        let planner = preferences.planner
        let needsModel = needsSetup(planner)
        if !destinations.isEmpty {
            let role = checksOnly ? "Checks · " : ""
            return (needsModel ? "Set up AI · " : "") + role + destinations.joined(separator: " + ")
        }
        if needsModel { return "Set up AI" }
        if preferences.useClassifier && preferences.classifier.connection != planner.connection {
            return planner.barName + " · " + preferences.classifier.connection.rawValue + " checks"
        }
        return (planner.connection == .managed ? "On Mac · " : "Server · ") + planner.barName
    }

    private func modelHint(_ route: Route, classifier: Bool = false) -> BarHint {
        if needsSetup(route) {
            if classifier { return BarHint(text: Inference.classifierSetup, recovery: .classifier) }
            return BarHint(
                text: offeredEdit?.undo == false
                    ? "Choose Edit, then Return. The original needs AI."
                    : "Press Return to see built-in commands. Your text stays here.",
                recovery: .models)
        }
        if classifier && route.remote {
            return BarHint(text: "Return shares the action and text with \(route.host) for review.")
        }
        let name = route.connection == .managed ? route.barName : route.host
        return BarHint(text: classifier ? "Return checks the action with \(name)" : "Return asks \(name)")
    }

    private var checksOnly: Bool { preferences.useClassifier && !preferences.planner.remote }

    func barModelLink(_ hint: BarHint?) -> (label: String, remote: Bool, classifier: Bool) {
        if let checker = hint?.checker {
            return ("Checks · " + checker, preferences.classifier.remote, true)
        }
        if hint?.recovery == .classifier && builtIns.isEmpty && localAlternative == nil {
            return ("Action checks", false, true)
        }
        let destinations = preferences.destinations
        let openChecks = !destinations.isEmpty && checksOnly && !needsSetup(preferences.planner)
        return (barModelLabel(destinations), !destinations.isEmpty, openChecks)
    }

    private var findCheckHint: BarHint {
        let route = preferences.classifier
        if needsSetup(route) { return modelHint(route, classifier: true) }
        let name = route.connection == .managed ? route.barName : route.host
        return BarHint(text: "Return may send your search to \(name) before review.", findChecker: name)
    }

    private func requirement(for command: Command) -> BarHint? {
        if preferences.mode == .guide && command.controlsApp {
            return BarHint(text: "Guide only explains.", recovery: .review)
        }
        if preferences.sight == .off && command.needsScreen {
            return BarHint(text: "Choose Text or Vision to read the screen.", recovery: .access)
        }
        return nil
    }

    private static let literalFind = "Use “Find:” before the exact words to search this app."

    // A starter asks for a title. Conversational parsing can otherwise remove
    // punctuation or a trailing “please” and launch a different application.
    var needsExactTitle: Bool {
        guard preparingLaunch else { return false }
        guard draft.utf8.prefix(8001).count <= 8000 else { return true }
        let command = preview?.command ?? Command.parse(draft)
        // “!Open Search” can still parse as Command-F after folding.
        // Keep explicit “Find on page” and “Press Command F” available.
        if command == .act(.key("cmd+f")) {
            return draft.range(of: "open", options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }
        guard let title = Command.literalLaunchTitle(in: draft) else { return false }
        guard case .act(.open(let name)) = command else { return true }
        return !name.utf8.elementsEqual(title.utf8)
    }

    private func starterPrompt(_ starter: Starter) -> String? {
        switch starter {
        case .open: return "Add the exact app name."
        case .point: return "Add the visible label to point to."
        case .type:
            guard let shortcut = registeredShortcut else {
                return "Select a field, then click back here to add text."
            }
            return "Select the field, then return with " + shortcut + " to add text."
        case .find: return "Add the words to find in the current app."
        default: return nil
        }
    }

    var draftHint: BarHint? {
        guard !draft.isEmpty, !hasMarkedText() else { return nil }
        if let typingIssue { return BarHint(text: typingIssue) }
        // A correction can replace a pending action without another sharing grant.
        // Budget prompts reserve Return for the current request.
        if !ordinaryBar {
            guard live == nil, !confirmingLive, pendingBudget == nil, !composing,
                preferences.useClassifier, preferences.mode != .guide,
                draft.utf8.prefix(8001).count <= 8000, canSubmitDraft
            else { return nil }
            let command = Command.parse(draft)
            if case .find = command { return findCheckHint }
            let route = preferences.classifier
            guard command.controlsApp, requirement(for: command) == nil, route.remote, !needsSetup(route)
            else { return nil }
            if case .act(let action) = command, (try? action.validate()) == nil { return nil }
            let host = route.host
            return BarHint(text: "Return may send your draft to \(host) for review.", actionChecker: host)
        }
        guard draft.utf8.prefix(8001).count <= 8000 else {
            return BarHint(text: "Shorten your request to 8,000 bytes.")
        }
        let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        if let starter = Starter.incomplete(trimmed), let prompt = starterPrompt(starter) {
            if preferences.useClassifier, preferences.mode != .guide, starter != .point {
                let hint =
                    starter == .find ? findCheckHint : modelHint(preferences.classifier, classifier: true)
                return BarHint(
                    text: prompt + " " + hint.text, recovery: hint.recovery, findChecker: hint.findChecker)
            }
            return BarHint(text: prompt)
        }
        if needsExactTitle { return BarHint(text: "Put the exact app name in quotes.") }
        if let followUp = browserFollowUp(trimmed) { return commandHint(Command.parse(followUp)) }
        // A prior sharing grant can make the very next Return contact the checker.
        if preview?.command == nil, preferences.useClassifier, preferences.mode != .guide {
            let command = Command.parse(trimmed)
            if case .find = command { return findCheckHint }
            return command.controlsApp ? modelHint(preferences.classifier, classifier: true) : nil
        }
        guard let command = preview?.command else { return nil }
        let text = trimmed.lowercased()
        if command == .model, Command.isQuotedExample(draft) {
            return BarHint(text: "Add an instruction, or remove the quotation marks to run the command.")
        }
        if !builtIns.isEmpty, localAlternative == nil {
            if checksNeedSetup {
                return BarHint(text: "Nothing sent. Action checks need a model.", recovery: .classifier)
            }
            let hasSearch = builtIns.contains { $0.starter == .find && $0.text != Starter.find.draft }
            if hasSearch { return BarHint(text: "Nothing sent. Choose Find to use the whole phrase.") }
            return BarHint(text: "Nothing sent. Choose a command to edit.")
        }
        if let action = localAlternative {
            let hint = commandHint(action)
            return BarHint(text: "⌘Return fills the bar first. " + hint.text, recovery: hint.recovery)
        }
        return commandHint(command, text: text)
    }

    private func commandHint(_ command: Command, text: String = "") -> BarHint {
        if let hint = requirement(for: command) { return hint }
        if case .workflow(let steps, let browser) = command,
            !preferences.useClassifier
                || (!preferences.classifier.remote && !needsSetup(preferences.classifier))
        {
            let names = ([browser?.rawValue].compactMap { $0 } + steps.map(\.label)).joined(separator: " → ")
            let verb = preferences.mode == .fullAccess ? "Run" : "Review"
            return BarHint(text: "\(verb) · \(names)")
        }
        if preferences.mode == .fullAccess && command.controlsApp {
            if preferences.useClassifier
                && (preferences.classifier.remote || needsSetup(preferences.classifier))
            {
                return modelHint(preferences.classifier, classifier: true)
            }
            if case .act(.visit(let visit)) = command {
                return BarHint(text: "Return opens \(visit.url.absoluteString) in \(visit.browser.rawValue).")
            }
            return BarHint(
                text: preferences.useClassifier
                    ? "Return checks and runs this action without review."
                    : "Return runs this action without review.")
        }
        if command.controlsApp && preferences.useClassifier {
            if case .find = command { return findCheckHint }
            return modelHint(preferences.classifier, classifier: true)
        }
        switch command {
        case .model:
            let hint = modelHint(preferences.planner)
            if text.hasPrefix("type:") {
                return BarHint(
                    text: hint.text + " · Use Type followed by a space for literal text.",
                    recovery: hint.recovery)
            }
            if text.hasPrefix("search for ") {
                if hint.recovery == .models {
                    return BarHint(
                        text: Self.literalFind + " Return shows built-in commands.", recovery: .models)
                }
                return BarHint(
                    text: hint.text + " · " + Self.literalFind,
                    recovery: hint.recovery)
            }
            return hint
        case .watchUntil: return modelHint(preferences.planner)
        case .locate(_, .some):
            if needsSetup(preferences.planner) { return BarHint(text: "Checks visible text on this Mac.") }
            return BarHint(text: "Checks visible text first. May ask AI if there’s no match.")
        case .locate(_, nil): return BarHint(text: "Return looks for the label, then asks before clicking.")
        case .clickPrevious:
            return BarHint(text: "Return checks the last highlighted label again, then asks before clicking.")
        case .read, .watch: return BarHint(text: "Reads visible text on this Mac.")
        case .stop: return BarHint(text: "Return stops the task.")
        case .act(.type):
            if registeredShortcut == nil {
                return BarHint(text: "Select the field, click back in this bar, then press Return to review.")
            }
            return BarHint(text: "Select the field first. Return opens a typing review.")
        case .find:
            return BarHint(
                text: preferences.mode == .review
                    ? "No model. Review Find, then the search text."
                    : "No model. Opens Find, then asks before typing.")
        case .act(.answer(Command.findControlHelp)): return BarHint(text: Command.findControlHelp)
        case .workflow(let steps, let browser):
            return BarHint(
                text: "Matches \(steps.count) named controls in \(browser?.rawValue ?? "this window").")
        case .fill(let fields):
            return BarHint(
                text: "Select the empty \(fields[0].label) field first. Each field is checked in Tab order.")
        case .act(.open(let name)): return BarHint(text: "Return opens \(name).")
        case .act(.visit(let visit)):
            return BarHint(
                text: "Review \(visit.url.absoluteString) in \(visit.browser.rawValue) before opening.")
        case .act(.scroll(let delta, _)):
            let direction = delta < 0 ? "up" : "down"
            return BarHint(
                text:
                    "Return scrolls \(direction) \(delta.magnitude) px at the pointer. Over the bar, it uses screen center."
            )
        case .act(let action) where Policy.decision(action, mode: preferences.mode, direct: true) == .review:
            return BarHint(text: "Return opens a review before this action.")
        case .act, .edit: return BarHint(text: "Built-in command · No model needed")
        }
    }

    private var canRestoreFailure: Bool {
        guard case .failed = phase else { return false }
        return ordinaryBar && draft.isEmpty && !lastRequest.isEmpty && !hasMarkedText()
    }

    var failureRecovery: BarHint.Recovery? { failureHint?.recovery }

    var failureHint: BarHint? {
        guard case .failed(let issue) = phase, canRestoreFailure,
            let command = DraftPreview.read(lastRequest, mode: preferences.mode, suggest: false)?.command
        else { return nil }
        if let hint = requirement(for: command) { return BarHint(text: issue, recovery: hint.recovery) }
        if runner.failedModel == .classifier || (issue == Inference.classifierSetup && checksNeedSetup) {
            return BarHint(text: issue, recovery: .classifier)
        }
        if runner.failedModel == .planner
            || (issue == Inference.plannerSetup && needsSetup(preferences.planner))
        {
            return BarHint(text: issue, recovery: .models)
        }
        // Phase exposes only the description. Match the exact DesktopError and
        // an operation that needs this permission. Opening Access grants nothing.
        if command.controlsApp, issue == "Allow Accessibility for Bellyflop to control other apps." {
            if case .act(.open) = command { return nil }
            return BarHint(
                text: "To control apps, click Request next to \(AccessView.accessName).",
                recovery: .permissions)
        }
        if command.needsScreen,
            issue == "Allow Screen Recording for Bellyflop, then quit and reopen it."
        {
            return BarHint(
                text: "Request Screen Recording, then reopen Bellyflop. Quitting clears this draft.",
                recovery: .permissions)
        }
        return nil
    }

    func keepDraftForSettings() {
        // A settings change alone should never transcribe speech into the bar.
        if canRestoreFailure && lastOrigin != .spoken {
            draft = lastRequest
            preparingLaunch = lastOrigin == .launchStarter
        }
    }

    func showModels(classifier: Bool = false) {
        keepDraftForSettings()
        showActionChecks = classifier
        openSettings(.models)
    }

    func recover(_ recovery: BarHint.Recovery) {
        guard ordinaryBar, !hasMarkedText(),
            recovery == draftHint?.recovery || recovery == failureRecovery
        else { return }
        if case .failed = phase {
            keepDraftForSettings()
            stop()
        }
        switch recovery {
        case .review:
            preferences.mode = .review
            focus()
        case .access, .permissions: openSettings(.access)
        case .models: showModels()
        case .classifier: showModels(classifier: true)
        }
    }
}

extension Route {
    var barName: String { model == "qwen3.5:2b" ? "Qwen 3.5 2B" : title }
}
