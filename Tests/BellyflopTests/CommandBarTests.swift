import AppKit
import Carbon.HIToolbox
import Flight
import SwiftUI
import Testing

@testable import Bellyflop

/// No workspace queries, event monitors, live input or network connections.
@MainActor @Suite(.timeLimit(.minutes(1))) final class CommandBarTests {
    @Test func fullAccessIsOptInAndPersistsAcrossSessions() throws {
        var prefs = Preferences()
        #expect(prefs.mode == .review)
        prefs.mode = .fullAccess
        let restored = try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(prefs.persistable))
        #expect(restored.settings.mode == .fullAccess)
        #expect(restored.liveSettings.mode == .fullAccess)
    }

    private final class Pad: Computer, Reasoner {
        var steps: [Action] = []
        var requests: [Request] = []
        var observations = 0
        var screenReads = 0
        var rejectPlanner = false
        var denial: String?
        func clear() {}
        func observe(image: Bool, ocr: Bool) async throws -> Observation {
            observations += 1
            if image || ocr { screenReads += 1 }
            if image || ocr, let denial { throw FlightError.message(denial) }
            return Observation(app: "Pad", pid: 43, displayID: 1, text: ocr ? "[371,62] Export" : "")
        }
        func observeFindField(after scene: Observation) async throws -> Observation {
            try #require(steps.last == .key("cmd+f"))
            return scene
        }
        func checkTypingTarget(on scene: Observation) throws {
            if let denial { throw FlightError.message(denial) }
        }
        func perform(_ action: Action, on scene: Observation, pace: Pace) async throws {
            if let denial { throw FlightError.message(denial) }
            steps.append(action)
        }
        func predict(_ request: Request) async throws -> Reply {
            requests.append(request)
            if rejectPlanner && !request.review { throw FlightError.message("No planner installed.") }
            return Reply(request.review ? #"{"verdict":"review"}"# : #"{"action":"answer","text":"Ready"}"#)
        }
    }

    private let app = AppModel(preview: true)
    private let pad = Pad()
    private let events = AsyncStream.makeStream(of: Phase.self)

    init() {
        app.installed = true
        app.currentTarget = { VoiceTarget(pid: 43, displayID: 1) }
        app.runner = Runner(computer: pad, model: pad)
        app.runner.onPhase = { [weak app, events] phase in
            app?.phase = phase
            if case .running = phase { return }
            events.continuation.yield(phase)
        }
    }

    private func next() async throws -> Phase {
        var iterator = events.stream.makeAsyncIterator()
        return try #require(await iterator.next())
    }

    private func offer(_ input: String = "Move down a bit") async throws -> DraftEdit {
        app.editDraft(input)
        await app.previewTask?.value
        return try #require(app.offeredEdit)
    }

    @Test func shortcutLeavesPlainReturnAndTabAlone() {
        for key in [UInt16(kVK_Return), UInt16(kVK_ANSI_KeypadEnter)] {
            #expect(BarShortcut.resolve(key, nil, .command) == .editSuggestion)
            #expect(BarShortcut.resolve(key, nil, []) == nil)
            #expect(BarShortcut.resolve(key, nil, [.command, .option]) == nil)
            #expect(BarShortcut.resolve(key, nil, [.command, .shift]) == nil)
        }
        #expect(BarShortcut.resolve(UInt16(kVK_Tab), nil, []) == nil)
        #expect(BarShortcut.resolve(UInt16(kVK_Tab), nil, [.shift]) == nil)
        #expect(BarShortcut.resolve(UInt16(kVK_Space), " ", []) == nil)
    }

    @Test func returnSendsOriginalWhileOfferIsVisible() async throws {
        let change = try await offer()
        #expect(change.text == "Scroll down")
        #expect(app.draftHint?.text == "Return asks Qwen 3.5 2B")
        app.submitDraft()
        #expect(app.offeredEdit == nil)
        app.applyEdit(change)
        #expect(try await next() == .done("Ready"))
        #expect(pad.steps.isEmpty && pad.requests.count == 1)
        #expect(pad.requests.first?.prompt.contains("Move down a bit") == true)
        #expect(app.draft.isEmpty)
    }

    @Test(arguments: [false, true])
    func returnAlwaysUsesTheSameParser(waitForHint: Bool) async throws {
        let text = "Type:Hello"
        app.editDraft(text)
        if waitForHint { await app.previewTask?.value }
        app.submitDraft()
        let result = try await next()
        switch Command.parse(text) {
        case .act(.type(let payload)):
            guard case .approval(let approval) = result else {
                Issue.record("Typing must wait for approval")
                return
            }
            #expect(payload == "Hello" && approval.detail == Action.type(payload).summary)
            #expect(pad.steps.isEmpty && pad.requests.isEmpty)
            app.runner.approve(approval)
            _ = try await next()
            #expect(pad.steps == [.type("Hello")] && pad.requests.isEmpty)
        case .model:
            #expect(result == .done("Ready") && pad.steps.isEmpty)
            #expect(pad.requests.count == 1 && pad.requests.first?.prompt.contains(text) == true)
        default:
            Issue.record("Unexpected dispatch for literal typing")
        }
        #expect(app.offeredEdit == nil && app.draft.isEmpty)
    }

    @Test func editIsReversibleAfterAnAnswerAndRunsOnlyAfterReturn() async throws {
        app.phase = .done("323")
        var focused = 0
        app.focus = { focused += 1 }
        let change = try await offer()
        app.applyEdit(change)
        #expect(app.draft == "Scroll down" && focused == 1)
        #expect(pad.observations == 0 && pad.steps.isEmpty && pad.requests.isEmpty)
        let undo = try #require(app.offeredEdit)
        #expect(undo.undo)
        app.applyEdit(undo)
        #expect(app.draft == "Move down a bit" && focused == 2)
        app.applyEdit(change)
        #expect(app.draft == "Move down a bit")
        app.editDraft("Move down a little")
        let again = try await offer()
        app.applyEdit(again)
        app.submitDraft()
        guard case .done = try await next() else {
            Issue.record("No scroll")
            return
        }
        #expect(pad.steps == [.scroll(540, at: nil)] && pad.requests.isEmpty)
    }

    @Test func quickActionStillPassesThroughClassifierAndApproval() async throws {
        app.preferences.useClassifier = true
        app.applyEdit(try await offer("Bring up Safari"))
        #expect(app.draft == "Open Safari")
        #expect(app.draftHint?.text.contains("checks") == true)
        #expect(pad.observations == 0 && pad.requests.isEmpty)
        app.submitDraft()
        guard case .approval(let request) = try await next() else {
            Issue.record("Missing approval")
            return
        }
        #expect(request.kind == .action && request.detail == "Open Safari")
        #expect(pad.steps.isEmpty && pad.requests.count == 1 && pad.requests[0].review)
        app.runner.approve(request)
        guard case .done = try await next() else {
            Issue.record("Missed approval")
            return
        }
        #expect(pad.steps == [.open("Safari")])
    }

    @Test func manualEditsInvalidateBothOfferAndUndo() async throws {
        let previous = try await offer()
        app.editDraft("Type stop")
        app.applyEdit(previous)
        #expect(app.draft == "Type stop" && app.offeredEdit == nil)
        app.applyEdit(try await offer())
        let undo = try #require(app.offeredEdit)
        app.editDraft("Type literal")
        app.applyEdit(undo)
        #expect(app.draft == "Type literal" && app.offeredEdit == nil)
        #expect(pad.observations == 0 && pad.requests.isEmpty)
    }

    @Test func switchingSessionsInvalidatesTheOfferEvenIfTheTextStaysTheSame() async throws {
        for setting in [\AppModel.confirmingLive, \.starting, \.listening] {
            app.editDraft("")
            let stale = try await offer()
            app[keyPath: setting] = true
            app[keyPath: setting] = false
            app.applyEdit(stale)
            #expect(app.draft == "Move down a bit" && app.offeredEdit == nil)
        }
        #expect(pad.requests.isEmpty && pad.observations == 0)
    }

    @Test func guideAllowsPointersButCannotOfferControl() async throws {
        app.installed = false
        let old = try await offer()
        app.preferences.mode = .guide
        app.applyEdit(old)
        #expect(app.offeredEdit == nil)
        for input in ["Bring up Safari", "Find Café 42 on this page", "Move down a bit"] {
            #expect(DraftPreview.read(input, mode: .guide, suggest: true)?.edit == nil)
        }
        let pointer = try await offer("Where is Save?")
        app.submitDraft()
        #expect(app.draftHint?.recovery == .access && app.offeredEdit == pointer)
        app.applyEdit(pointer)
        #expect(app.draft == "Point to Save")
        #expect(app.draftHint?.recovery == .access)
        #expect(pad.observations == 0 && pad.requests.isEmpty)
    }

    @Test func inactiveOffersCannotReappearAfterStopOrInterruption() async throws {
        for phase in [
            Phase.running("Thinking"), .paused, .approval(Approval("Review", "Step")),
            .approval(Approval("Budget", "Limit", kind: .budget)),
            .approval(Approval("Share", "Prompt", kind: .sharing)),
        ] {
            app.editDraft("")
            let edit = try await offer()
            app.phase = phase
            app.applyEdit(edit)
            #expect(app.offeredEdit == nil && app.draft == "Move down a bit")
            app.phase = .idle
            #expect(app.offeredEdit == nil)
        }
        app.editDraft("")
        let edit = try await offer()
        app.escape()
        app.escape()
        app.applyEdit(edit)
        #expect(app.draft == "Move down a bit" && app.offeredEdit == nil)
        app.editDraft("Bring up Safari")
        let pending = app.previewTask
        app.stop()
        await pending?.value
        #expect(app.offeredEdit == nil && app.draft == "Bring up Safari")
        #expect(pad.observations == 0 && pad.requests.isEmpty)
    }

    @Test func callbacksCompositionAndLiveNeverOfferOrChangeText() async throws {
        app.installed = false
        let edit = try await offer()
        app.hasMarkedText = { true }
        app.applyEdit(edit)
        app.submitDraft()
        #expect(app.draft == "Move down a bit" && app.runner.lastGoal.isEmpty)
        app.composing = true
        app.editDraft("Bring up Safari")
        app.submit()
        #expect(app.draft == "Bring up Safari" && app.runner.lastGoal.isEmpty)
        #expect(app.previewTask == nil && app.offeredEdit == nil)
        app.composing = false
        app.hasMarkedText = { false }
        app.requestPreview()
        await app.previewTask?.value
        #expect(app.offeredEdit?.text == "Open Safari")
        app.confirmingLive = true
        app.editDraft("Move down a bit")
        #expect(app.offeredEdit == nil && app.previewTask == nil)
        app.confirmingLive = false
        app.live = LiveSession.sample()
        #expect(app.draft.isEmpty)
        app.editDraft("Bring up Safari")
        #expect(app.offeredEdit == nil && app.previewTask == nil)
        app.live = nil
        #expect(app.draft == "Move down a bit" && app.offeredEdit == nil)
        app.applyEdit(edit)
        #expect(app.draft == "Move down a bit")
        // Re-enter the restored request to create a fresh suggestion.
        app.editDraft("")
        let prior = try await offer()
        app.onVoice(.partial("Move down a bit"))
        app.applyEdit(prior)
        #expect(app.offeredEdit == nil && app.draft == "Move down a bit")
        #expect(pad.observations == 0 && pad.requests.isEmpty)
        app.onVoice(.final("Move down a bit"))
        #expect(try await next() == .done("Ready"))
        #expect(app.offeredEdit == nil && pad.steps.isEmpty && pad.requests.count == 1)
    }

    @Test func rapidEditsAndLongPastesDoNotLeaveStaleSuggestions() async throws {
        let start = ContinuousClock.now
        for _ in 0..<30 {
            app.editDraft("Bring up Safari")
            app.editDraft("Move down a bit")
        }
        app.editDraft("Where is Save?")
        await app.previewTask?.value
        #expect(app.offeredEdit?.text == "Point to Save")
        print("Bar · 61 changes to final visible candidate in \(start.duration(to: .now))")
        app.editDraft(String(repeating: "x", count: 100_000))
        #expect(app.previewTask == nil && app.offeredEdit == nil)
        #expect(app.draftHint?.text.contains("8,000") == true)
        let spaced = "Move down a bit" + String(repeating: " ", count: 160)
        #expect(DraftPreview.read(spaced, mode: .review, suggest: true)?.edit == nil)
    }

    @Test func routingFeedbackMatchesParserAndKeepsLiteralsPrivate() async {
        app.preferences.planner = Route(.openAI)
        for input in [
            "Type:Hello", "Type:Stop", "Search for terms and conditions", "Search for now then later",
            "Type Hello", "Type: Stop", "Search for Coral", "Open Safari", "17 times 19?", "Stop",
        ] {
            app.editDraft(input)
            await app.previewTask?.value
            #expect(app.preview?.command == Command.parse(input))
            #expect(app.offeredEdit == nil)
            let planner = Command.parse(input) == .model
            #expect(app.draftHint?.text.contains("api.openai.com") == planner)
            #expect(app.draftHint?.text.contains("Hello") == false)
        }
        #expect(pad.observations == 0 && pad.requests.isEmpty)
    }

    @Test(arguments: [false, true], [false, true])
    func unknownRequestStaysLocalWhenSetupIsMissing(waitForHint: Bool, sendButton: Bool) async throws {
        app.installed = false
        app.preferences.sight = .vision
        pad.rejectPlanner = true
        let original = "  Summarize yesterday’s orchard notes  "
        try #require(Command.parse(original) == .model && Command.suggestion(for: original) == nil)
        app.editDraft(original)
        let pending = app.previewTask
        if waitForHint { await pending?.value }
        if sendButton { app.submit() } else { app.submitDraft() }
        if app.phase.active { _ = try await next() }
        await pending?.value
        print(
            "Unknown · waited \(waitForHint) · click \(sendButton) · kept \(app.draft == original) · screen \(pad.screenReads) · model \(pad.requests.count)"
        )
        #expect(app.draft == original && app.phase == .idle && app.lastRequest.isEmpty)
        #expect(pad.observations == 0 && pad.requests.isEmpty && app.runner.calls == 0)
        #expect(app.offeredEdit == nil && pad.steps.isEmpty)
        let choices = app.builtIns
        #expect(
            choices.map(\.text) == [
                "Launch ", "Type ", "Find: ", "Scroll down", "Read screen", "Point to ", "Scroll up",
            ])
        #expect(choices.map(\.shortcut) == Array(1...7))
        app.submitDraft()
        #expect(app.builtIns == choices && app.draft == original)
        #expect(app.editAnnouncement == app.draftHint?.text && app.editAnnouncement != nil)
        app.applyEdit(try #require(choices.first))
        #expect(app.draft == "Launch " && pad.steps.isEmpty && app.builtIns.isEmpty)
        app.submitDraft()
        #expect(app.draft == "Launch " && app.phase == .idle && pad.observations == 0)
        app.editDraft(app.draft + "Safari")
        app.submitDraft()
        #expect(try await next() == .done("Open Safari"))
        #expect(pad.steps == [.open("Safari")] && pad.screenReads == 0 && pad.requests.isEmpty)
    }

    @Test(arguments: [Mode.guide, .review, .assist], [Connection.managed, .anthropic])
    func labelMissWithoutPlannerKeepsTheRequest(_ mode: Mode, _ connection: Connection) async throws {
        app.installed = false
        app.preferences.planner = Route(connection)
        app.preferences.mode = mode
        app.preferences.sight = .vision
        app.preferences.useClassifier = true
        app.preferences.classifier = Route(.openAI)
        pad.rejectPlanner = true
        let request = "  Point to Cafe\u{301}  "
        app.editDraft(request)
        await app.previewTask?.value
        #expect(app.draftHint?.text.contains("on this Mac") == true)
        app.submitDraft()
        guard case .failed(let message) = try await next() else {
            Issue.record("The label is missing")
            return
        }
        #expect(message.contains("visible") && app.failureRecovery == nil)
        #expect(pad.screenReads == 1 && pad.requests.isEmpty && pad.steps.isEmpty)
        #expect(app.runner.history.isEmpty && app.runner.calls == 0)
        app.restoreDraft()
        try #require(try await next() == .idle)
        #expect(app.draft.utf8.elementsEqual(request.utf8))
        #expect(pad.screenReads == 1 && pad.steps.isEmpty)
        app.editDraft("Point to Export")
        app.submitDraft()
        #expect(try await next() == .done("Found “Export”."))
        #expect(pad.screenReads == 2 && pad.requests.isEmpty)
        #expect(pad.steps == [.mark(Mark(.pointer, at: Point(371, 62), text: "Export"))])
    }

    @Test func configuredLabelPlannerStillHandlesAnUnquotedMiss() async throws {
        app.preferences.planner = Route(.ollama)
        app.installed = false
        app.preferences.sight = .text
        app.editDraft("Point to the archive")
        app.submitDraft()
        #expect(try await next() == .done("Ready"))
        #expect(pad.screenReads == 2 && pad.requests.count == 1 && pad.steps.isEmpty)
    }

    @Test(arguments: [Mode.guide, .review])
    func unresolvedPointKeepsAnEmptyPrefixSafeAndDrawsOnlyAfterReturn(_ mode: Mode) async throws {
        app.installed = false
        app.preferences.mode = mode
        app.preferences.sight = .text
        let text = "  Mark the position of the Export label  "
        app.editDraft(text)
        app.submitDraft()
        let point = try #require(app.builtIns.first { $0.text == "Point to " })
        app.applyEdit(point)
        app.submitDraft()
        #expect(!app.canSubmitDraft && app.draft == "Point to ")
        #expect(app.editAnnouncement?.contains("label") == true)
        app.editDraft("Point to Export")
        app.applyEdit(try #require(app.offeredEdit))
        app.applyEdit(point)
        #expect(app.draft.utf8.elementsEqual(text.utf8) && pad.observations == 0)
        app.applyEdit(try #require(app.builtIns.first { $0.text == "Point to " }))
        app.editDraft("Point to Export")
        app.submitDraft()
        #expect(try await next() == .done("Found “Export”."))
        #expect(pad.steps == [.mark(Mark(.pointer, at: Point(371, 62), text: "Export"))])
        #expect(pad.screenReads == 1 && pad.requests.isEmpty)
    }

    @Test(arguments: ["Find", "Search"])
    func unresolvedOpenCannotSilentlyBecomeAnotherAction(_ name: String) async throws {
        app.installed = false
        app.preferences.mode = .assist
        app.editDraft("I need a new workspace in Preview")
        app.submitDraft()
        let open = try #require(app.builtIns.first { $0.starter == .open })
        app.applyEdit(open)
        #expect(!app.canSubmitDraft)
        app.editDraft(app.draft + name)
        app.stop()
        try #require(try await next() == .idle)
        app.refreshBarHint()
        try #require(app.offeredEdit == nil && pad.steps.isEmpty)
        app.submit()
        #expect(try await next() == .done("Open " + name))
        #expect(pad.steps == [.open(name)] && pad.requests.isEmpty)
        #expect(Command.parse("Open " + name) == .act(.key("cmd+f")))
    }

    @Test(arguments: ["Calendar!", "Forecast!", "Safari please"])
    func changingModelKeysPreservesAnExactLaunchDraft(_ name: String) throws {
        app.installed = false
        app.editDraft("I need a new workspace in Preview")
        app.submitDraft()
        app.applyEdit(try #require(app.builtIns.first { $0.starter == .open }))
        app.editDraft(app.draft + name)
        try #require(!app.canSubmitDraft)
        app.changeModelKey {}
        #expect(app.draft == "Launch " + name)
        #expect(!app.canSubmitDraft)
        #expect(app.builtIns.isEmpty && app.offeredEdit == nil)
        #expect(pad.steps.isEmpty && pad.requests.isEmpty)
        app.editDraft("Launch “" + name + "”")
        #expect(app.canSubmitDraft)
    }

    @Test(arguments: [
        "\"A Stone\"", "“A Stone”", "‘A Stone’", "«A Stone»", "「A Stone」", "『A Stone』", "„A Stone“",
    ])
    func launchStarterAcceptsAllQuotedAppNames(_ title: String) async throws {
        app.installed = false
        app.editDraft("I need that other application")
        app.submitDraft()
        app.applyEdit(try #require(app.builtIns.first { $0.starter == .open }))
        app.editDraft(app.draft + title)
        await app.previewTask?.value
        #expect(Command.parse(app.draft) == .act(.open("A Stone")))
        try #require(app.canSubmitDraft && pad.steps.isEmpty && pad.requests.isEmpty)
        app.submitDraft()
        #expect(try await next() == .done("Open A Stone"))
        #expect(pad.steps == [.open("A Stone")] && pad.requests.isEmpty)
    }

    @Test(arguments: [
        " Launch Calendar!", "launch Calendar!", "LaUnCh BAR-7.doc", "Launch Calendar!",
        "Please launch Calendar!", "Could you launch Calendar!", "Launch\tBAR-7.doc",
    ])
    func editingTheLaunchPrefixKeepsTheExactTitleGuard(_ text: String) async throws {
        app.installed = false
        app.editDraft("I need that other application")
        app.submitDraft()
        app.applyEdit(try #require(app.builtIns.first { $0.starter == .open }))
        app.editDraft("LaunchCalendar!")
        app.editDraft(text)
        app.installed = true
        try #require(!app.canSubmitDraft)
        await app.previewTask?.value
        app.submitDraft()
        #expect(app.draft == text && !app.canSubmitDraft)
        #expect(pad.steps.isEmpty && pad.requests.isEmpty && pad.observations == 0)
        app.editDraft("   lAUnch «Calendar!»")
        try #require(app.canSubmitDraft)
        app.submitDraft()
        #expect(try await next() == .done("Open Calendar!"))
        #expect(pad.steps == [.open("Calendar!")] && pad.requests.isEmpty)
    }

    @Test func replacingALaunchStillAllowsAnotherTaskAndAnExplicitReset() throws {
        app.installed = false
        app.editDraft("I need that other application")
        app.submitDraft()
        app.applyEdit(try #require(app.builtIns.first { $0.starter == .open }))
        for request in ["Help", "Stop", "17 × 19", "Type Launch Calendar!"] {
            app.editDraft(request)
            #expect(app.canSubmitDraft)
        }
        app.editDraft("")
        app.editDraft("Launch Calendar!")
        #expect(app.canSubmitDraft)
    }

    @Test(arguments: ["Calendar!", "Forecast!", "Safari please"])
    func launchStarterNeverNormalizesAnExactTitle(_ name: String) async throws {
        app.installed = false
        app.editDraft("I need that other application")
        app.submitDraft()
        app.applyEdit(try #require(app.builtIns.first { $0.starter == .open }))
        app.editDraft(app.draft + name)
        app.stop()
        try #require(try await next() == .idle)
        app.preferences.mode = .assist
        app.refreshBarHint()
        try #require(!app.canSubmitDraft && app.draftHint?.text.contains("quotes") == true)
        app.submit()
        #expect(app.phase == .idle && pad.steps.isEmpty && pad.requests.isEmpty)
        app.editDraft("Launch “" + name + "”")
        try #require(app.canSubmitDraft)
        app.submitDraft()
        #expect(try await next() == .done("Open " + name))
        #expect(pad.steps == [.open(name)] && pad.requests.isEmpty)
    }

    @Test(arguments: [false, true])
    func retryingALaunchStillAsksForTheExactName(afterSettings: Bool) async throws {
        app.installed = false
        app.editDraft("I need a new workspace in Preview")
        app.submitDraft()
        app.applyEdit(try #require(app.builtIns.first { $0.starter == .open }))
        app.editDraft(app.draft + "Calendar")
        pad.denial = "No matching app."
        app.submitDraft()
        try #require(try await next() == .failed("No matching app."))
        if afterSettings { app.keepDraftForSettings() } else { app.restoreDraft() }
        app.editDraft(app.draft + "!")
        #expect(app.draft == "Launch Calendar!" && !app.canSubmitDraft)
        #expect(pad.requests.isEmpty && pad.steps.isEmpty)
    }

    @Test(arguments: [AppModel.Starter.open, .point])
    func emptyStarterStillPromptsForInputAfterStop(_ starter: AppModel.Starter) async throws {
        app.installed = false
        app.preferences.sight = .vision
        app.preferences.useClassifier = true
        app.preferences.classifier = Route(.openAI)
        app.editDraft("Organise this workspace")
        app.submitDraft()
        app.applyEdit(try #require(app.builtIns.first { $0.starter == starter }))
        app.stop()
        app.refreshBarHint()
        await app.previewTask?.value
        app.editDraft(String(starter.draft.dropLast()))
        let hint = try #require(app.draftHint)
        #expect(hint.text.contains(starter == .open ? "app name" : "visible label"))
        #expect(hint.text.contains("api.openai.com") == (starter == .open))
        app.submit()
        #expect(!app.canSubmitDraft && app.offeredEdit == nil && app.builtIns.isEmpty)
        #expect(pad.observations == 0 && pad.requests.isEmpty)
    }

    @Test(arguments: [AppModel.Starter.calculate, .help])
    func guideKeepsLocalAnswersWithAnUnconfiguredChecker(_ starter: AppModel.Starter) async throws {
        app.installed = false
        app.preferences.mode = .guide
        app.preferences.useClassifier = true
        app.preferences.classifier = Route(.studio)
        app.editDraft("Describe the afternoon schedule")
        app.submitDraft()
        #expect(app.builtIns.map(\.shortcut) == [2, 3])
        app.applyEdit(try #require(app.builtIns.first { $0.starter == starter }))
        app.submitDraft()
        #expect(try await next() == .done(starter == .help ? Command.help : "323"))
        #expect(pad.observations == 0 && pad.requests.isEmpty && pad.steps.isEmpty)
    }

    @Test func unresolvedShortcutsIncludeOnlyAvailableCommands() throws {
        app.installed = false
        app.editDraft("Describe the afternoon schedule")
        app.submitDraft()
        #expect(!app.builtIns.contains { $0.text == "Read screen" || $0.text == "Point to " })
        let old = try #require(app.builtIns.first { $0.starter == .type })
        app.preferences.useClassifier = true
        app.applyEdit(old)
        #expect(app.draft == "Describe the afternoon schedule")
        app.submitDraft()
        #expect(app.builtIns.contains { $0.text == "Help" })
        #expect(!app.builtIns.contains { $0.starter == .type })
        #expect(app.draftHint?.recovery == .classifier && pad.requests.isEmpty)
        let blocked = app.builtIns
        app.submitDraft()
        #expect(app.builtIns == blocked && pad.observations == 0)
    }

    @Test func remoteCheckerIsNamedBeforeFirstOrSubsequentReturn() async throws {
        app.installed = false
        app.preferences.useClassifier = true
        app.preferences.classifier = Route(.openAI)
        app.editDraft("Describe the afternoon schedule")
        app.submitDraft()
        app.applyEdit(try #require(app.builtIns.first { $0.starter == .type }))
        for draft in ["Type ", "Type Blue", "Type Blue violet"] {
            app.editDraft(draft)
            #expect(app.draftHint?.text.contains("api.openai.com") == true)
            #expect(app.draftHint?.text.contains("Blue") == false)
        }
        await app.previewTask?.value
        #expect(app.draftHint?.text.contains("api.openai.com") == true)
        #expect(pad.observations == 0 && pad.requests.isEmpty && pad.steps.isEmpty)
    }

    @Test func findNamesItsCheckerBeforePreviewAndOpensItsSettings() async {
        var page: Page?
        app.openSettings = { page = $0 }
        app.preferences.planner = Route(.openAI)
        app.preferences.useClassifier = true
        app.preferences.classifier = Route(.compatible)
        app.preferences.classifier.url = "https://checks.example:9443/v1"
        app.preferences.classifier.model = "test-checker"
        app.editDraft("Find: Café")
        let immediate = app.draftHint
        #expect(immediate?.text == "Return may send your search to checks.example:9443 before review.")
        let link = app.barModelLink(immediate)
        #expect(link.label == "Checks · checks.example:9443" && link.classifier && link.remote)
        await app.previewTask?.value
        #expect(app.draftHint == immediate)
        app.showModels(classifier: link.classifier)
        #expect(page == .models && app.showActionChecks && app.draft == "Find: Café")
        app.preferences.classifier.model = ""
        #expect(app.draftHint?.recovery == .classifier && app.barModelLink(app.draftHint).classifier)
        #expect(pad.requests.isEmpty && pad.steps.isEmpty)
    }

    @Test func findCorrectionDisclosesTheExistingGrantBeforeReturn() async throws {
        app.preferences.useClassifier = true
        app.preferences.classifier = Route(.openAI)
        app.editDraft("Find: Coral")
        let original = app.draftHint
        app.submitDraft()
        guard case .approval(let grant) = try await next() else {
            Issue.record("Missing grant")
            return
        }
        try #require(grant.kind == .sharing && pad.requests.isEmpty)
        app.runner.approve(grant)
        guard case .approval(let first) = try await next() else {
            Issue.record("Missing review")
            return
        }
        #expect(first.kind == .action && pad.requests.count == 1)
        app.editDraft("Find: Quartz")
        #expect(!app.ordinaryBar && app.draftHint == original && original?.findChecker == "api.openai.com")
        app.submitDraft()
        guard case .approval(let revised) = try await next() else {
            Issue.record("Missing correction")
            return
        }
        #expect(revised.kind == .action && pad.requests.count == 2)
        #expect(pad.requests.last?.prompt.contains("Quartz") == true && pad.steps.isEmpty)
        app.runner.stop()
    }

    @Test func typingCorrectionNamesOnlyTheCheckerBeforeResubmission() async throws {
        app.preferences.planner = Route(.openAI)
        app.preferences.useClassifier = true
        app.preferences.classifier = Route(.compatible)
        app.preferences.classifier.url = "https://check.example/v1"
        app.preferences.classifier.model = "test-checker"
        app.editDraft("Type: first")
        app.submitDraft()
        guard case .approval(let grant) = try await next() else {
            Issue.record("Missing grant")
            return
        }
        try #require(grant.kind == .sharing && pad.requests.isEmpty)
        app.runner.approve(grant)
        guard case .approval(let original) = try await next() else {
            Issue.record("Missing typing review")
            return
        }
        app.editDraft("Type: revised")
        let hint = try #require(app.draftHint)
        let link = app.barModelLink(hint)
        #expect(!app.ordinaryBar && !app.canEditTyping(original) && app.builtIns.isEmpty)
        #expect(link.label == "Checks · check.example" && link.remote && link.classifier)
        #expect(hint.checkAnnouncement == "Return may send your draft to check.example for review.")
        #expect(pad.requests.count == 1 && pad.steps.isEmpty)
        app.submitDraft()
        guard case .approval(let replacement) = try await next() else {
            Issue.record("Missing revised review")
            return
        }
        #expect(replacement.kind == .action && replacement.id != original.id)
        #expect(pad.requests.count == 2 && pad.requests.last?.prompt.contains("revised") == true)
        app.runner.stop()
    }

    @Test func warningKeepsTheTypedDisclosureButBudgetAndCompositionSuppressIt() {
        app.preferences.useClassifier = true
        app.preferences.classifier = Route(.openAI)
        app.voiceIssue = AppModel.missingWhisper
        app.editDraft("Type: revised")
        #expect(app.draftHint?.actionChecker == "api.openai.com")
        #expect(!app.ordinaryBar && app.builtIns.isEmpty && app.offeredEdit == nil)
        app.composing = true
        #expect(app.draftHint == nil)
        app.composing = false
        app.phase = .approval(Approval("Budget", "Limit", kind: .budget))
        #expect(app.draftHint == nil && app.draft == "Type: revised")
        #expect(pad.requests.isEmpty && pad.steps.isEmpty)
    }

    @Test func longUnknownRequestNeverDependsOnTheSuggestionLimit() async throws {
        app.modelsRoute = app.preferences.planner
        app.preferences.sight = .vision
        pad.rejectPlanner = true
        let original = "  Sort these records by date " + String(repeating: "Δ ", count: 70)
        try #require(original.utf8.count > 160 && Command.parse(original) == .model)
        app.editDraft(original)
        app.submitDraft()
        if app.phase.active { _ = try await next() }
        #expect(app.draft == original && app.phase == .idle)
        #expect(!app.builtIns.isEmpty)
        #expect(pad.observations == 0 && pad.requests.isEmpty && pad.steps.isEmpty)
    }

    @Test(arguments: [AppModel.Starter.find, .type])
    func restoreUnknownRequestAfterFillingAStarter(_ starter: AppModel.Starter) async throws {
        app.installed = false
        let original = "  Summarize yesterday’s orchard notes  "
        app.editDraft(original)
        app.submitDraft()
        let choice = try #require(app.builtIns.first { $0.starter == starter })
        app.applyEdit(choice)
        #expect(app.draft == starter.draft && !app.canSubmitDraft)
        let stale = try #require(app.offeredEdit)
        app.editDraft(starter.draft + "C")
        #expect(app.offeredEdit?.undo == true)
        app.applyEdit(stale)
        #expect(app.draft == starter.draft + "C")
        app.editDraft(starter.draft + "Café 42")
        await app.previewTask?.value
        app.applyEdit(try #require(app.offeredEdit))
        #expect(app.draft == original && !app.builtIns.isEmpty)
        app.applyEdit(choice)
        #expect(app.draft == original && pad.observations == 0 && pad.requests.isEmpty)
    }

    @Test(arguments: [false, true])
    func theTypedOfferIsReversibleAndSilentUntilExplicitReview(_ delayed: Bool) async throws {
        app.installed = false
        let original = "Enter ‘Cafe\u{301}  74’ here"
        let payload = "Cafe\u{301}  74"
        app.editDraft(original)
        if delayed { await app.previewTask?.value }
        app.submitDraft()
        app.submitDraft()
        try #require(app.draft == original && app.runner.lastGoal.isEmpty)
        let fill = try #require(app.offeredEdit)
        let announcement = try #require(app.editAnnouncement)
        #expect(announcement.contains("Type") && !announcement.contains("74"))
        #expect(fill.text.utf8.elementsEqual(("Type: " + payload).utf8))
        app.applyEdit(fill)
        app.applyEdit(try #require(app.offeredEdit))
        #expect(app.draft.utf8.elementsEqual(original.utf8))
        app.applyEdit(fill)
        #expect(app.draft == original)
        app.submitDraft()
        app.applyEdit(try #require(app.offeredEdit))
        #expect(pad.requests.isEmpty && pad.steps.isEmpty && pad.observations == 0)
        app.submitDraft()
        guard case .approval(let approval) = try await next() else {
            Issue.record("The literal must be reviewed")
            return
        }
        #expect(approval.detail == Action.type(payload).summary && pad.steps.isEmpty)
        app.runner.approve(approval)
        #expect(try await next() == .done("Typed the requested text."))
        #expect(pad.steps == [.type(payload)] && pad.requests.isEmpty)
    }

    @Test func spokenTypingIsNotOfferedAsATypedCorrection() async throws {
        app.submit("Type in 74")
        guard case .approval(let request) = try await next() else {
            Issue.record("Expected a typing review")
            return
        }
        #expect(!app.canEditTyping(request))
        app.editTyping(request)
        #expect(app.phase == .approval(request) && app.draft.isEmpty)
        app.stop()
    }

    @Test(
        .enabled(if: ProcessInfo.processInfo.environment["BELLYFLOP_TEST_BAR"] == "1"),
        arguments: [true, false])
    func replacingTheWholeTypingFieldNeverRunsANewCommand(returnKey: Bool) async throws {
        _ = NSApplication.shared
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 508, height: 280),
            styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let view = NSHostingView(
            rootView: PanelView(app: app) { [weak window] in window?.firstResponder }
                .environment(\.accessibilityEnabled, true))
        view.sizingOptions = []
        window.contentView = view
        func currentField() async throws -> NSTextView {
            view.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(100))
            view.layoutSubtreeIfNeeded()
            try #require(!window.isKeyWindow && !window.isVisible)
            return try #require(window.firstResponder as? NSTextView)
        }
        let payload = "Cafe\u{301} 🍣"
        app.editDraft("Type: " + payload)
        let first = try await currentField()
        if returnKey {
            first.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        } else {
            app.submitDraft()
        }
        guard case .approval(let request) = try await next() else {
            Issue.record("Missing review")
            return
        }
        app.focusID += 1
        let original = try await currentField()
        let buttons = (view.accessibilityChildren() ?? []).map { $0 as AnyObject }
            .filter { $0.accessibilityRole?() == .button }
        let button = try #require(
            buttons.first { ($0.accessibilityTitle?() ?? $0.accessibilityLabel?()) == "Edit text" })
        let owner = try #require(original.delegate as? NSTextField)
        let other = NSTextField(string: "")
        view.addSubview(other)
        try #require(window.makeFirstResponder(other))
        try #require(button.accessibilityPerformPress?() == true)
        try #require(app.phase == .approval(request) && app.draft.isEmpty)
        try #require(other.currentEditor() === window.firstResponder)
        try #require(window.makeFirstResponder(owner))
        other.removeFromSuperview()
        _ = try await currentField()
        try #require(button.accessibilityPerformPress?() == true)
        let editor = try #require(window.firstResponder as? NSTextView)
        try #require(editor.delegate !== owner && app.phase == .idle)
        #expect(editor.string.utf8.elementsEqual(payload.utf8))
        #expect(editor.selectedRange() == NSRange(location: 0, length: payload.utf16.count))
        // Insert immediately, before another SwiftUI update or manual selection.
        editor.insertText("7", replacementRange: editor.selectedRange())
        editor.insertText("5", replacementRange: editor.selectedRange())
        try #require(try await next() == .idle)
        _ = try await currentField()
        try #require(editor.string == "75" && app.draft == "Type: 75")
        app.runner.approve(request)
        #expect(pad.steps.isEmpty)
        for replacement in ["Rewrite this", "Type: 74", "Open Calendar"] {
            editor.selectAll(nil)
            editor.insertText(replacement, replacementRange: editor.selectedRange())
            _ = try await currentField()
            #expect(app.draft == "Type: " + replacement)
            #expect(editor.string == replacement)
        }
        try #require(app.canSubmitDraft)
        app.submitDraft()
        guard case .approval(let fresh) = try await next() else {
            Issue.record("Expected literal text, never a launch or planner response")
            return
        }
        #expect(fresh.detail == Action.type("Open Calendar").summary)
        #expect(pad.steps.isEmpty && pad.requests.isEmpty)
        app.runner.approve(fresh)
        #expect(try await next() == .done("Typed the requested text."))
        #expect(pad.steps == [.type("Open Calendar")] && pad.requests.isEmpty)
    }

    @Test func missedEditsKeepCompositionAndLiteralStopSeparate() async throws {
        app.editDraft("Type: old")
        app.submitDraft()
        guard case .approval(let approval) = try await next() else {
            Issue.record("Missing review")
            return
        }
        app.editTyping(approval)
        app.hasMarkedText = { true }
        app.reconcileField("中")
        #expect(app.fieldText == "old")
        app.hasMarkedText = { false }
        app.reconcileField("Stop")
        #expect(app.draft == "Type: Stop" && app.textOnlyEditor)
        #expect(pad.steps.isEmpty && pad.requests.isEmpty)
    }

    @Test(
        .enabled(if: ProcessInfo.processInfo.environment["BELLYFLOP_TEST_BAR"] == "1"),
        arguments: [true, false], [true, false])
    func nativeUndoSubmitsOnlyTheVisibleText(correction: Bool, send: Bool) async throws {
        _ = NSApplication.shared
        let check = correction && send
        if check {
            app.preferences.useClassifier = true
            app.preferences.classifier = Route(.openAI)
        }
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 508, height: 280),
            styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let view = NSHostingView(
            rootView: PanelView(app: app) { [weak window] in window?.firstResponder }
                .environment(\.accessibilityEnabled, true))
        view.sizingOptions = []
        window.contentView = view
        func settle() async throws {
            view.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(80))
            view.layoutSubtreeIfNeeded()
            try #require(!window.isKeyWindow && !window.isVisible)
        }
        try await settle()
        let initial = try #require(window.firstResponder as? NSTextView)
        initial.insertText("Type: original", replacementRange: initial.selectedRange())
        try await settle()
        initial.breakUndoCoalescing()
        if correction {
            app.submitDraft()
            if check {
                guard case .approval(let grant) = try await next(), grant.kind == .sharing else {
                    Issue.record("Missing initial checker consent")
                    return
                }
                app.runner.approve(grant)
            }
            guard case .approval(let request) = try await next() else {
                Issue.record("Missing typing review")
                return
            }
            try await settle()
            app.editTyping(request)
            try #require(try await next() == .idle)
            try await settle()
        }
        let field = try #require(window.firstResponder as? NSTextView)
        let undo = try #require(field.undoManager)
        field.selectAll(nil)
        let discarded = correction ? "CarrotDiscarded" : "Open Notes"
        field.insertText(discarded, replacementRange: field.selectedRange())
        try await settle()
        field.breakUndoCoalescing()
        try #require(undo.canUndo)
        undo.undo()
        try await settle()
        try #require(field.string == (correction ? "original" : "Type: original"))
        #expect(app.fieldText == field.string)
        try #require(undo.canRedo)
        undo.redo()
        try await settle()
        #expect(field.string == discarded && field.string == app.fieldText)
        let selector = NSSelectorFromString("undo:")
        try #require(window.responds(to: selector))
        window.perform(selector, with: nil)
        try await settle()
        try #require(field.string == (correction ? "original" : "Type: original"))
        if send {
            let buttons = (view.accessibilityChildren() ?? []).map { $0 as AnyObject }
                .filter { $0.accessibilityRole?() == .button }
            let button = try #require(
                buttons.first { ($0.accessibilityTitle?() ?? $0.accessibilityLabel?()) == "Send" })
            try #require(button.accessibilityPerformPress?() == true)
        } else {
            field.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        }
        try await settle()
        guard case .approval(let review) = app.phase else {
            Issue.record("Expected the visible text for review")
            return
        }
        #expect(review.detail == Action.type("original").summary)
        #expect(pad.requests.count == (check ? 2 : 0) && pad.steps.isEmpty)
        #expect(!pad.requests.contains { $0.prompt.contains(discarded) })
        app.stop()
    }

    @Test(
        .enabled(if: ProcessInfo.processInfo.environment["BELLYFLOP_TEST_BAR"] == "1"),
        arguments: ["return", "send", "resign", "prepared"], [false, true])
    func fieldDisagreementCannotLaunchAnApp(_ path: String, stale: Bool) async throws {
        _ = NSApplication.shared
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 508, height: 230),
            styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let view = NSHostingView(
            rootView: PanelView(app: app) { [weak window] in window?.firstResponder }
                .environment(\.accessibilityEnabled, true))
        view.sizingOptions = []
        window.contentView = view
        func settle() async throws {
            view.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(85))
            view.layoutSubtreeIfNeeded()
            try #require(!window.isKeyWindow && !window.isVisible)
        }
        func pressSend() throws {
            let buttons = (view.accessibilityChildren() ?? []).map { $0 as AnyObject }
            let send = try #require(
                buttons.first { ($0.accessibilityTitle?() ?? $0.accessibilityLabel?()) == "Send" })
            try #require(send.accessibilityPerformPress?() == true)
        }
        try await settle()
        let editor = try #require(window.firstResponder as? NSTextView)
        if path == "prepared" {
            app.prepare(.safari)
        } else {
            editor.insertText("Launch Carrot", replacementRange: editor.selectedRange())
        }
        try await settle()
        try #require(app.draft == (path == "prepared" ? "Open Safari" : "Launch Carrot"))
        // Omit the binding notification to exercise the final comparison alone.
        if stale { editor.string = "Type: keep" }
        if path == "resign" {
            try #require(window.makeFirstResponder(nil))
            try await settle()
        }
        if path == "return" || path == "prepared" {
            editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        } else {
            try pressSend()
        }
        try await settle()
        #expect(pad.requests.isEmpty)
        if stale {
            #expect(pad.steps.isEmpty && pad.observations == 0 && app.phase == .idle)
            try #require(app.draft == "Type: keep")
            try pressSend()
            try await settle()
            guard case .approval(let next) = app.phase else {
                Issue.record("The visible request should be available for a fresh review")
                return
            }
            #expect(next.detail == Action.type("keep").summary && pad.steps.isEmpty && pad.requests.isEmpty)
            app.stop()
        } else {
            #expect(pad.steps == [.open(path == "prepared" ? "Safari" : "Carrot")])
        }
    }

    @Test func correctingTextStaysLiteralUntilAnExplicitExit() async throws {
        app.editDraft("Type: Old")
        app.submitDraft()
        guard case .approval(let request) = try await next() else {
            Issue.record("Missing typing approval")
            return
        }
        app.editTyping(request)
        try #require(try await next() == .idle)
        let original = app.draftID
        for input in ["", " hello", "hello ", "a\nb", String(repeating: "a", count: 4001)] {
            app.editField(input)
            #expect(app.textOnlyEditor && app.fieldText == input && !app.canSubmitDraft)
            #expect(app.draftHint != nil)
            app.submitDraft()
        }
        #expect(pad.steps.isEmpty && pad.requests.isEmpty && app.phase == .idle)
        for input in ["Stop", "Open Calendar", "Type: 74", "a\u{301}👍🏽"] {
            app.editField(input)
            #expect(app.canSubmitDraft && Command.parse(app.draft) == .act(.type(input)))
        }
        app.live = LiveSession.sample()
        #expect(!app.textOnlyEditor && app.fieldText.isEmpty)
        app.editField("an unrelated question")
        app.live = nil
        #expect(app.textOnlyEditor && app.fieldText == "a\u{301}👍🏽")
        app.changeModelKey({})
        app.showCommand(original)
        #expect(app.textOnlyEditor)
        app.hasMarkedText = { true }
        app.showCommand(app.draftID)
        #expect(app.textOnlyEditor && !app.canSubmitDraft)
        app.hasMarkedText = { false }
        app.currentTarget = { nil }
        app.submitDraft()
        #expect(app.textOnlyEditor && app.fieldText == "a\u{301}👍🏽")
        let editor = app.draftID
        app.showCommand(editor)
        #expect(!app.textOnlyEditor && app.draftID != editor && app.fieldText == app.draft)
        app.reset()
        #expect(app.draft.isEmpty && !app.textOnlyEditor)
    }

    @Test func budgetNamesTheOriginalLaunchWhileANewTitleIsBeingEdited() async throws {
        app.preferences.useClassifier = true
        app.preferences.maxCalls = 2
        app.editDraft("Type an example")
        app.submitDraft()
        guard case .approval = try await next() else {
            Issue.record("Missing first review")
            return
        }
        app.stop()
        try #require(try await next() == .idle)
        app.editDraft("Launch “Calendar!”")
        app.submitDraft()
        guard case .approval(let budget) = try await next() else {
            Issue.record("Expected budget prompt")
            return
        }
        try #require(budget.kind == .budget)
        app.editDraft("Launch “Notes”")
        let detail = app.approvalDetail(budget)
        #expect(detail.contains("Open “Calendar!”") && !detail.contains("Notes"))
        app.reconcileField("Type: keep")
        #expect(app.draft == "Type: keep" && app.pendingBudget == budget)
        app.reconcileField("Stop")
        #expect(app.draft.isEmpty && app.pendingBudget == nil && pad.steps.isEmpty && pad.requests.count == 1)
    }

    @Test func editingPendingTextWithdrawsOnlyItsOwnApproval() async throws {
        app.editDraft("Type in 74")
        app.submitDraft()
        guard case .approval(let first) = try await next() else {
            Issue.record("Expected a typing review")
            return
        }
        #expect(first.detail == Action.type("in 74").summary)
        try #require(app.canEditTyping(first))
        app.editDraft("Another request")
        app.editTyping(first)
        #expect(app.draft == "Another request" && app.phase == .approval(first))
        app.editDraft("")
        app.editTyping(first)
        #expect(try await next() == .idle)
        #expect(app.draft == "Type: in 74")
        app.runner.approve(first)
        #expect(pad.steps.isEmpty)
        app.editDraft("Type: 74")
        app.submitDraft()
        guard case .approval(let second) = try await next() else {
            Issue.record("Expected a new typing review")
            return
        }
        app.editTyping(first)
        app.runner.approve(first)
        #expect(app.phase == .approval(second) && second.id != first.id && app.draft.isEmpty)
        #expect(second.detail == Action.type("74").summary && pad.steps.isEmpty)
        app.runner.approve(second)
        #expect(try await next() == .done("Typed the requested text."))
        #expect(pad.steps == [.type("74")] && pad.requests.isEmpty)
    }

    @Test func editedTypingStillNeedsAFreshDestination() async throws {
        let payload = "Cafe\u{301}  № 3! then Stop"
        app.editDraft("Type " + payload)
        app.submitDraft()
        guard case .approval(let request) = try await next() else {
            Issue.record("Expected a typing review")
            return
        }
        app.hasMarkedText = { true }
        #expect(!app.canEditTyping(request))
        app.hasMarkedText = { false }
        try #require(app.canEditTyping(request))
        app.editTyping(request)
        #expect(try await next() == .idle)
        #expect(app.draft.utf8.elementsEqual(("Type: " + payload).utf8))
        app.currentTarget = { nil }
        app.submitDraft()
        app.runner.approve(request)
        #expect(app.voiceIssue == AppModel.missingTarget && pad.steps.isEmpty)
        #expect(app.draft.utf8.elementsEqual(("Type: " + payload).utf8))
    }

    @Test func unknownCorrectionWithdrawsOldApprovalWithoutScreenOrModelWork() async throws {
        app.installed = false
        app.preferences.sight = .vision
        pad.rejectPlanner = true
        app.editDraft("Type:old draft")
        app.submitDraft()
        guard case .approval(let previous) = try await next() else {
            Issue.record("Expected a typing review")
            return
        }
        let correction = "  Wait, use a different note instead.  "
        app.editDraft(correction)
        app.submitDraft()
        app.runner.approve(previous)
        #expect(try await next() == .idle)
        #expect(app.draft == correction && !app.builtIns.isEmpty)
        #expect(pad.steps.isEmpty && pad.screenReads == 0 && pad.requests.isEmpty)
    }

    @Test(arguments: [("Bring up Safari", "Open Safari"), ("Move down a bit", "Scroll down")])
    func editingAfterAMissingTargetRestoresTheOrdinaryBar(_ replacement: String, _ expected: String)
        async throws
    {
        app.installed = false
        app.preferences.sight = .vision
        pad.rejectPlanner = true
        app.currentTarget = { nil }
        app.editDraft("Type:old draft")
        app.submitDraft()
        try #require(try await next() == .idle && !app.voiceIssue.isEmpty)
        app.editDraft(replacement)
        app.submitDraft()
        if app.phase.active { _ = try await next() }
        #expect(app.draft == replacement && app.offeredEdit?.text == expected && app.voiceIssue.isEmpty)
        #expect(pad.observations == 0 && pad.requests.isEmpty)
    }

    @Test func unknownGuideRequestsOfferOnlyNonControlEdits() async throws {
        app.installed = false
        app.preferences.mode = .guide
        app.editDraft("Bring up Safari")
        app.submitDraft()
        #expect(app.builtIns.map(\.text) == ["17 × 19", "Help"])
        #expect(app.builtIns.map(\.shortcut) == [2, 3])
        app.applyEdit(try #require(app.builtIns.first { $0.starter == .calculate }))
        #expect(app.draft == "17 × 19" && app.phase == .idle)
        app.submitDraft()
        #expect(try await next() == .done("323"))
        #expect(pad.steps.isEmpty && pad.requests.isEmpty && pad.observations == 0)
    }

    @Test(arguments: [false, true])
    func ambiguousFindCanStillRestoreTheOriginalAfterReturn(waitForHint: Bool) async throws {
        app.installed = false
        let original = "  Help me organize the autumn collection  "
        app.editDraft(original)
        app.submitDraft()
        app.applyEdit(try #require(app.builtIns.first { $0.starter == .find }))
        let query = "Search for terms and conditions"
        app.editDraft(query)
        try #require(Command.parse(query) == .model)
        let pending = app.previewTask
        if waitForHint { await pending?.value }
        app.submitDraft()
        await pending?.value
        app.submitDraft()
        #expect(app.draft == query && pad.requests.isEmpty && pad.observations == 0)
        #expect(app.draftHint?.text.contains("Choose Find") == true)
        let undo = try #require(app.offeredEdit)
        #expect(undo.undo)
        app.applyEdit(undo)
        #expect(app.draft == original && !app.builtIns.isEmpty)
    }

    @Test func findStarterPreservesTheWholePhraseWithoutAPlanner() async throws {
        app.installed = false
        app.prepare(.find)
        try #require(try await next() == .idle)
        try #require(app.draft == "Find: " && !app.canSubmitDraft)
        #expect(app.draftHint?.text.contains("current app") == true)
        app.editDraft(app.draft + "Research and Development")
        app.submitDraft()
        guard case .approval(let shortcut) = try await next() else {
            Issue.record("Find did not reach the first review")
            return
        }
        #expect(shortcut.detail == "Press cmd+f")
        #expect(app.findReview?.step == .shortcut)
        #expect(app.lastRequest == "Find: Research and Development")
        #expect(pad.requests.isEmpty && pad.steps.isEmpty)
        app.stop()
    }

    @Test func convertACompoundSearchWithoutRetypingOrSendingIt() throws {
        let original = "Search for Terms  and Conditions"
        app.installed = false
        app.editDraft(original)
        app.submitDraft()
        let find = try #require(app.builtIns.first { $0.starter == .find })
        app.applyEdit(find)
        #expect(app.draft == "Find: Terms  and Conditions")
        #expect(app.preview?.command == .find("Terms  and Conditions"))
        app.applyEdit(try #require(app.offeredEdit))
        #expect(app.draft == original && pad.steps.isEmpty && pad.observations == 0)
        #expect(pad.requests.isEmpty)
    }

    @Test func standaloneQuoteDoesNotAdvertiseAProvider() async {
        app.preferences.planner = Route(.openAI)
        app.editDraft("“Open Notes”")
        await app.previewTask?.value
        #expect(app.draftHint?.text.contains("quotation marks") == true)
        #expect(app.draftHint?.text.contains("api.openai.com") == false)
        #expect(pad.steps.isEmpty && pad.observations == 0 && pad.requests.isEmpty)
    }

    @Test func choicesExpireOnStopModeChangeCompositionAndPlannerSetup() async throws {
        app.installed = false
        let question = "Explain this paragraph"
        app.editDraft(question)
        await app.previewTask?.value
        #expect(app.draftHint?.text.contains("Press Return") == true)
        app.submitDraft()
        let stale = try #require(app.builtIns.first)
        app.stop()
        try #require(try await next() == .idle)
        app.applyEdit(stale)
        #expect(app.builtIns.isEmpty && app.draft == question)
        app.submitDraft()
        let control = try #require(app.builtIns.first)
        app.preferences.mode = .guide
        app.applyEdit(control)
        #expect(app.builtIns.isEmpty && app.draft == question)
        app.submitDraft()
        let guide = try #require(app.builtIns.first)
        app.composing = true
        app.submitDraft()
        app.composing = false
        app.applyEdit(guide)
        #expect(app.builtIns.isEmpty && app.draft == question)
        app.submitDraft()
        let last = try #require(app.builtIns.first)
        app.installed = true
        app.applyEdit(last)
        #expect(app.draft == question && app.builtIns.isEmpty && pad.observations == 0)
        app.submitDraft()
        #expect(try await next() == .done("Ready"))
        #expect(pad.requests.count == 1 && pad.requests.first?.prompt.contains(question) == true)
    }

    @Test func browserFollowUpRequiresSuccessfulNavigationAndFreshApproval() async throws {
        app.installed = false
        app.preferences.useClassifier = false
        #expect(app.browserFollowUp("Go to YouTube there") == nil)
        app.submit("Open Safari")
        #expect(try await next() == .done("Open Safari"))
        app.editDraft("Now open YouTube there")
        #expect(app.draftHint?.text.contains("www.youtube.com") == true)
        app.submitDraft()
        guard case .approval(let first) = try await next() else {
            Issue.record("Missing browser review")
            return
        }
        #expect(first.detail == "Open https://www.youtube.com/ in Safari")
        app.runner.approve(first)
        #expect(try await next() == .done("Sent https://www.youtube.com/ to Safari."))
        app.submit("GitHub instead.")
        guard case .approval(let second) = try await next() else {
            Issue.record("A different site requires another review")
            return
        }
        #expect(second.id != first.id && second.detail == "Open https://github.com/ in Safari")
        app.stop()
        app.runner.approve(second)
        #expect(app.browserFollowUp("Open Wikipedia there") == nil)
        #expect(pad.requests.isEmpty && pad.steps.count == 2 && pad.screenReads == 0)
    }

    @Test func localChoiceStillRequiresClassifierSharingAndReview() async throws {
        app.preferences.planner = Route(.studio)
        app.preferences.useClassifier = true
        app.preferences.classifier = Route(.openAI)
        app.editDraft("Describe the afternoon schedule")
        app.submitDraft()
        app.applyEdit(try #require(app.builtIns.first { $0.starter == .type }))
        app.editDraft("Type Stop")
        #expect(pad.requests.isEmpty && pad.observations == 0)
        app.submitDraft()
        guard case .approval(let sharing) = try await next() else {
            Issue.record("Missing classifier consent")
            return
        }
        #expect(sharing.kind == .sharing && pad.requests.isEmpty && pad.steps.isEmpty)
        app.runner.approve(sharing)
        guard case .approval(let review) = try await next() else {
            Issue.record("Missing typing approval")
            return
        }
        #expect(review.kind == .action && review.detail == Action.type("Stop").summary)
        #expect(pad.steps.isEmpty && pad.requests.count == 1 && pad.requests.first?.review == true)
        app.runner.approve(review)
        #expect(try await next() == .done("Typed the requested text."))
        #expect(pad.steps == [.type("Stop")])
    }

    @Test func watchUntilWithoutAPlannerDoesNotStartCapture() async throws {
        app.installed = false
        app.preferences.sight = .vision
        let text = "Tell me when the last receipt is ready."
        app.editDraft(text)
        app.submitDraft()
        #expect(app.draft == text && !app.builtIns.isEmpty && app.runner.lastGoal.isEmpty)
        #expect(pad.requests.isEmpty && pad.observations == 0)
    }

    @Test(arguments: ["내일", "柱", "Cafe\u{301}", "Stop"])
    func composingInAStarterKeepsOnlyAFreshUndo(_ word: String) async throws {
        app.installed = false
        let original = "  Explain tomorrow’s itinerary  "
        app.editDraft(original)
        app.submitDraft()
        let field: AppModel.Starter = word == "柱" ? .find : .type
        app.applyEdit(try #require(app.builtIns.first { $0.starter == field }))
        let stale = try #require(app.offeredEdit)
        app.hasMarkedText = { true }
        app.composing = true
        app.editDraft(field.draft + word)
        app.submitDraft()
        #expect(app.offeredEdit == nil && app.builtIns.isEmpty && app.previewTask == nil)
        app.hasMarkedText = { false }
        app.composing = false
        app.requestPreview()
        await app.previewTask?.value
        app.applyEdit(stale)
        #expect(app.draft.utf8.elementsEqual((field.draft + word).utf8))
        let current = try #require(app.offeredEdit)
        #expect(current.undo && current.id != stale.id)
        app.applyEdit(current)
        #expect(app.draft.utf8.elementsEqual(original.utf8))
        #expect(pad.observations == 0 && pad.requests.isEmpty && pad.steps.isEmpty)
    }

    @Test(arguments: [
        "  Type Café 42  ", "  Search for Cedar  ", "  Scroll down  ", "  Read screen  ",
    ])
    func deniedAccessOffersOnlyTheRelevantSettingsAndKeepsTheDraft(_ text: String) async throws {
        let reading = Command.parse(text) == .read
        app.preferences.mode = reading ? .guide : .review
        app.preferences.sight = .vision
        app.installed = false
        app.hotkeyIssue = "Shortcut unavailable"
        let denial =
            reading
            ? "Allow Screen Recording for Bellyflop, then quit and reopen it."
            : "Allow Accessibility for Bellyflop to control other apps."
        pad.denial = denial
        var visited: [Page] = []
        app.openSettings = { visited.append($0) }
        app.editDraft(text)
        app.submitDraft()
        var result = try await next()
        if case .approval(let key) = result {
            try #require(key.kind == .action && key.detail == Action.key("cmd+f").summary)
            app.runner.approve(key)
            result = try await next()
        }
        try #require(result == .failed(denial))
        #expect(visited.isEmpty && pad.steps.isEmpty && pad.requests.isEmpty)
        let remedy = try #require(app.failureRecovery)
        #expect(remedy == .permissions)
        #expect(app.failureHint?.text.contains(reading ? "Screen Recording" : AccessView.accessName) == true)
        let count = pad.observations
        app.recover(remedy)
        app.recover(remedy)
        #expect(visited == [.access] && app.draft.utf8.elementsEqual(text.utf8))
        #expect(pad.observations == count && pad.steps.isEmpty && pad.requests.isEmpty)
        #expect(app.registeredShortcut == nil && app.phase == .idle)
    }

    @Test func settingsRetainTheFailedRequestWithoutReplacingACorrectionOrRevivingStoppedWork() {
        let original = "  Read screen  "
        app.lastRequest = original
        app.phase = .failed("Choose Text or Vision to read the screen.")
        app.hasMarkedText = { true }
        app.keepDraftForSettings()
        #expect(app.draft.isEmpty)
        app.hasMarkedText = { false }
        app.keepDraftForSettings()
        #expect(app.draft == original)
        app.editDraft("New words")
        app.keepDraftForSettings()
        #expect(app.draft == "New words")
        app.draft = ""
        app.stop()
        app.keepDraftForSettings()
        #expect(app.draft.isEmpty && pad.observations == 0 && pad.steps.isEmpty && pad.requests.isEmpty)
    }

    @Test(arguments: ["gear", "models", "access", "edit"])
    func onlyExplicitEditingPutsTheFailedSpokenRequestInTheBar(_ path: String) async throws {
        let denial = "Allow Accessibility for Bellyflop to control other apps."
        let text = "Type Café 42"
        pad.denial = denial
        app.onVoice(.final(text))
        try #require(try await next() == .failed(denial))
        try #require(app.failureRecovery == .permissions)
        var visited: [Page] = []
        app.openSettings = { [weak app] page in
            app?.keepDraftForSettings()
            visited.append(page)
        }
        switch path {
        case "gear":
            app.openSettings(.start)
            #expect(visited == [.start])
        case "models":
            app.showModels()
            #expect(visited == [.models])
        case "access":
            app.recover(.permissions)
            #expect(visited == [.access])
        default:
            app.restoreDraft()
            #expect(visited.isEmpty)
        }
        #expect(app.draft == (path == "edit" ? text : ""))
        #expect(pad.requests.isEmpty && pad.screenReads == 0 && pad.steps.isEmpty)
    }

    @Test func missingTargetPreservesTheExactTypedRequest() {
        let original = "  Type Café 42  "
        app.currentTarget = { nil }
        app.editDraft(original)
        app.submitDraft()
        #expect(app.voiceIssue == AppModel.missingTarget && app.draft.utf8.elementsEqual(original.utf8))
        #expect(app.failureRecovery == nil && pad.observations == 0 && pad.requests.isEmpty)
    }

    @Test func accessRecoveryRequiresTheMatchingCommandAndDenial() {
        let control = "Allow Accessibility for Bellyflop to control other apps."
        let screen = "Allow Screen Recording for Bellyflop, then quit and reopen it."
        app.preferences.sight = .vision
        var pages: [Page] = []
        app.openSettings = { pages.append($0) }
        for (request, message) in [
            ("Type hi", "The target changed."), ("Type hi", control + " Unrelated message."),
            ("Type hi", screen), ("Read screen", control), ("Open Safari", control),
            ("Tell me a joke", control),
        ] {
            app.lastRequest = request
            app.phase = .failed(message)
            app.recover(.permissions)
            #expect(pages.isEmpty && app.draft.isEmpty && app.phase == .failed(message))
        }
    }

    @Test func setupAndFailureRecoveryKeepTheDraftAndNeverResend() async throws {
        var opened: [Page] = []
        app.openSettings = { opened.append($0) }
        app.installed = false
        app.editDraft("Explain this paragraph")
        await app.previewTask?.value
        #expect(app.draftHint?.recovery == .models)
        app.recover(.models)
        #expect(opened == [.models] && app.draft == "Explain this paragraph")
        app.installed = true
        app.modelsRoute = app.preferences.planner
        #expect(app.needsSetup(app.preferences.planner))
        app.modelList = [app.preferences.planner.model]
        #expect(!app.needsSetup(app.preferences.planner))
        app.phase = .failed("Choose Text or Vision")
        app.draft = ""
        app.lastRequest = "Point to Save"
        #expect(app.failureRecovery == .access)
        app.recover(.access)
        #expect(opened == [.models, .access] && app.draft == "Point to Save")
        app.preferences.mode = .guide
        app.editDraft("Open Safari")
        await app.previewTask?.value
        #expect(app.draftHint?.recovery == .review)
        app.recover(.review)
        #expect(app.preferences.mode == .review && app.draft == "Open Safari")
        #expect(pad.observations == 0 && pad.steps.isEmpty && pad.requests.isEmpty)
    }

    @Test func reviewerSetupTargetsTheClassifierAndFieldFailuresStayInTheBar() async throws {
        var page: Page?
        app.openSettings = { page = $0 }
        app.preferences.useClassifier = true
        app.preferences.classifier = Route(.studio)
        app.editDraft("Type hello")
        await app.previewTask?.value
        #expect(app.draftHint?.recovery == .classifier)
        app.recover(.classifier)
        #expect(page == .models && app.showActionChecks)
        #expect(app.draft == "Type hello" && pad.requests.isEmpty)
        app.draft = ""
        app.lastRequest = "Type hello"
        app.phase = .failed("Select an editable field.")
        #expect(app.failureRecovery == nil && app.showsPreviousResult)
        app.editDraft("Move down a bit")
        #expect(!app.showsPreviousResult)
        app.editDraft("")
        #expect(app.showsPreviousResult)
        app.showModels()
        #expect(!app.showActionChecks && app.draft == "Type hello")
    }

    @Test func knownMissingSetupStillPermitsBuiltIns() async throws {
        app.installed = false
        app.preferences.sight = .vision
        let edit = try await offer()
        #expect(app.draftHint?.text == "Choose Edit, then Return. The original needs AI.")
        app.submitDraft()
        #expect(app.draftHint?.text.contains("scrolls down 540 px at the pointer") == true)
        #expect(app.draftHint?.text.contains("screen center") == true)
        #expect(pad.observations == 0 && app.runner.calls == 0)
        app.applyEdit(edit)
        #expect(app.draft == "Scroll down" && app.draftHint?.recovery == nil)
        #expect(pad.steps.isEmpty && pad.requests.isEmpty)
        app.submitDraft()
        guard case .done = try await next() else {
            Issue.record("Expected direct scroll")
            return
        }
        #expect(pad.steps == [.scroll(540, at: nil)] && pad.requests.isEmpty && pad.screenReads == 0)
    }

    @Test(arguments: [false, true], [false, true])
    func missingPlannerPreservesTheRequestUntilExplicitEdit(waitForHint: Bool, sendButton: Bool) async throws {
        app.installed = false
        let original = "  Bring up Safari  "
        app.editDraft(original)
        let pending = app.previewTask
        if waitForHint { await pending?.value }
        let displayed = app.offeredEdit
        let start = ContinuousClock.now
        if sendButton { app.submit() } else { app.submitDraft() }
        print(
            "No planner · waited \(waitForHint) · click \(sendButton) · submission \(start.duration(to: .now))")
        #expect(app.draft == original && app.phase == .idle && app.runner.lastGoal.isEmpty)
        let edit = try #require(app.offeredEdit)
        #expect(edit.text == "Open Safari" && (displayed == nil || displayed == edit))
        #expect(app.draftHint?.text == "⌘Return fills the bar first. Return opens Safari.")
        #expect(app.editAnnouncement == "Command Return fills the bar with “Open Safari”. Return opens Safari.")
        await pending?.value
        app.submitDraft()
        #expect(app.offeredEdit == edit && app.draft == original)
        #expect(pad.observations == 0 && pad.requests.isEmpty && pad.steps.isEmpty)
        app.applyEdit(edit)
        #expect(app.draft == "Open Safari" && app.runner.lastGoal.isEmpty)
        let undo = try #require(app.offeredEdit)
        app.applyEdit(undo)
        #expect(app.draft == original && pad.steps.isEmpty && pad.requests.isEmpty)
        app.submitDraft()
        app.applyEdit(edit)
        #expect(app.draft == original)
        app.applyEdit(try #require(app.offeredEdit))
        app.submitDraft()
        #expect(try await next() == .done("Open Safari"))
        #expect(pad.steps == [.open("Safari")] && pad.requests.isEmpty)
    }

    @Test func findRetryClearsOnlyTheMissingTargetWarning() async throws {
        app.installed = false
        var checks = 0
        app.currentTarget = {
            checks += 1
            return nil
        }
        app.editDraft("Find Café 42 on this page")
        app.submitDraft()
        #expect(app.draftHint?.text.contains("Review Find") == true)
        app.applyEdit(try #require(app.offeredEdit))
        #expect(checks == 0 && app.draft == "Search for Café 42")
        app.submitDraft()
        #expect(try await next() == .idle)
        #expect(checks == 1 && !app.voiceIssue.isEmpty && pad.observations == 0)
        app.currentTarget = { VoiceTarget(pid: 43, displayID: 1) }
        app.submitDraft()
        for step in [FindReview.Step.shortcut, .text] {
            guard case .approval(let request) = try await next() else {
                Issue.record("Expected Find review")
                return
            }
            #expect(app.findReview?.step == step)
            app.runner.approve(request)
        }
        #expect(try await next() == .done("Entered the search text."))
        #expect(app.voiceIssue.isEmpty && pad.steps == [.key("cmd+f"), .type("Café 42")])
        app.editDraft("Bring up Safari")
        app.submitDraft()
        #expect(app.offeredEdit?.text == "Open Safari" && pad.requests.isEmpty)
        app.voiceIssue = "Voice unavailable"
        app.editDraft("Type Hello")
        app.submitDraft()
        #expect(app.voiceIssue == "Voice unavailable")
        app.runner.stop()
    }

    @Test func changedTargetAfterAcceptingFindCannotReachReview() async throws {
        app.installed = false
        app.editDraft("Find Café 42 on this page")
        app.submitDraft()
        app.applyEdit(try #require(app.offeredEdit))
        app.currentTarget = { VoiceTarget(pid: 44, displayID: 1) }
        app.submitDraft()
        guard case .failed = try await next() else {
            Issue.record("The pad still belongs to process 43")
            return
        }
        #expect(pad.steps.isEmpty && pad.requests.isEmpty && app.findReview == nil)
    }

    @Test func restoredModelTakesTheOriginalEvenAfterAnOffer() async throws {
        app.modelsRoute = app.preferences.planner
        app.editDraft("Bring up Safari")
        app.submitDraft()
        let previous = try #require(app.offeredEdit)
        app.modelList = [app.preferences.planner.model]
        #expect(app.draftHint?.text == "Return asks Qwen 3.5 2B")
        app.submitDraft()
        app.applyEdit(previous)
        #expect(try await next() == .done("Ready"))
        #expect(pad.requests.first?.prompt.contains("Bring up Safari") == true && pad.steps.isEmpty)
    }

    @Test(arguments: [false, true])
    func remotePermissionStaysWithTheChosenRole(classifier: Bool) async throws {
        app.installed = false
        if classifier {
            app.preferences.classifier = Route(.openAI)
            app.preferences.useClassifier = true
        } else {
            app.preferences.planner = Route(.openAI)
        }
        app.editDraft("Bring up Safari")
        app.submitDraft()
        if classifier {
            #expect(app.draftHint?.text.contains("shares the action and text with api.openai.com") == true)
            app.applyEdit(try #require(app.offeredEdit))
            #expect(pad.observations == 0 && pad.requests.isEmpty)
            app.submitDraft()
        }
        guard case .approval(let consent) = try await next() else {
            Issue.record("Missing sharing consent")
            return
        }
        #expect(consent.kind == .sharing && consent.title.contains("api.openai.com"))
        #expect(pad.requests.isEmpty && pad.steps.isEmpty)
        app.runner.approve(consent)
        let result = try await next()
        #expect(pad.requests.count == 1 && pad.requests.first?.review == classifier)
        #expect(pad.steps.isEmpty)
        if classifier {
            guard case .approval(let action) = result else {
                Issue.record("Missing action approval")
                return
            }
            #expect(action.kind == .action && action.detail == "Open Safari")
            app.runner.stop()
            app.runner.approve(action)
            #expect(app.phase == .idle && pad.steps.isEmpty)
        } else {
            #expect(result == .done("Ready") && pad.requests.first?.prompt.contains("Bring up Safari") == true)
        }
    }

    @Test func failedShortcutOffersClickFallbackAndKeepsTheEdit() async {
        app.hotkeyIssue = "Unavailable"
        app.prepare(.type)
        #expect(app.registeredShortcut == nil && app.draft == "Type ")
        #expect(app.draftHint?.text.contains("click") == true)
        #expect(app.draftHint?.text.contains(app.preferences.shortcut.rawValue) == false)
        app.editDraft("Type Hello")
        await app.previewTask?.value
        #expect(app.draftHint?.text.contains("click") == true)
        app.preferences.shortcut = .optionB
        app.hotkeyIssue = ""
        #expect(app.registeredShortcut == "⌥ B" && app.draft == "Type Hello")
        #expect(pad.requests.isEmpty && pad.steps.isEmpty)
    }

    @Test func findNamesOnlyTheTwoMatchingActionsAndRequiresSeparateApproval() async throws {
        app.editDraft("Search for Coral")
        app.submitDraft()
        guard case .approval(let first) = try await next() else {
            Issue.record("Expected Find shortcut review")
            return
        }
        let shortcut = try #require(app.findReview)
        #expect(shortcut.button == "Allow Find shortcut" && shortcut.id == first.id)
        #expect(shortcut.position == "Find · 1 of 2" && pad.steps.isEmpty)
        app.runner.approve(first)
        guard case .approval(let second) = try await next() else {
            Issue.record("Expected query review")
            return
        }
        let typing = try #require(app.findReview)
        #expect(typing.button == "Allow typing in Find" && typing.id == second.id)
        #expect(typing.position == "Find · 2 of 2" && !typing.announcement.contains("Coral"))
        #expect(typing.id != shortcut.id && app.findReview?.id == typing.id)
        app.runner.approve(first)
        #expect(pad.steps == [.key("cmd+f")] && app.findReview?.id == second.id)
        app.runner.approve(second)
        _ = try await next()
        #expect(pad.steps == [.key("cmd+f"), .type("Coral")] && app.findReview == nil)
    }

    @Test func unrelatedPromptsKeepTheirOwnButton() {
        app.lastRequest = "Search for Coral"
        let detail = Action.type("Coral").summary
        for kind in [Approval.Kind.sharing, .budget] {
            app.phase = .approval(Approval("Consent", detail, kind: kind))
            #expect(app.findReview == nil)
        }
        app.phase = .approval(Approval("Review", Action.type("Other").summary))
        #expect(app.findReview == nil)
        app.phase = .approval(Approval("Review", detail))
        app.preferences.mode = .assist
        #expect(app.findReview?.step == .text)
        app.live = LiveSession.sample()
        #expect(app.findReview == nil)
        app.live = nil
        app.lastRequest = "Type Coral"
        #expect(app.findReview == nil)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["BELLYFLOP_TEST_BAR"] == "1"))
    func offscreenFindButtonsNameAndApproveOnlyTheirOwnStep() async throws {
        _ = NSApplication.shared
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 508, height: 215),
            styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let view = NSHostingView(rootView: PanelView(app: app).environment(\.accessibilityEnabled, true))
        view.sizingOptions = []
        window.contentView = view
        app.editDraft("Search for Coral")
        app.submitDraft()
        for (index, name) in ["Allow Find shortcut", "Allow typing in Find"].enumerated() {
            guard case .approval = try await next() else {
                Issue.record("Missing Find review")
                return
            }
            try await Task.sleep(for: .milliseconds(150))
            view.layoutSubtreeIfNeeded()
            try #require(!window.isVisible && !window.isKeyWindow)
            // SwiftUI's in-process accessibility nodes expose the AppKit
            // selectors without declaring NSAccessibilityProtocol conformance.
            let buttons = (view.accessibilityChildren() ?? []).map { $0 as AnyObject }
                .filter { $0.accessibilityRole?() == .button }
            let names = buttons.compactMap { $0.accessibilityTitle?() ?? $0.accessibilityLabel?() }
            #expect(names.contains("Cancel") && names.filter { $0.hasPrefix("Allow") } == [name])
            let button = try #require(
                buttons.first { ($0.accessibilityTitle?() ?? $0.accessibilityLabel?()) == name })
            #expect(pad.steps.count == index)
            try #require(button.accessibilityPerformPress?() == true)
        }
        guard case .done = try await next() else {
            Issue.record("Find did not finish")
            return
        }
        #expect(pad.steps == [.key("cmd+f"), .type("Coral")] && pad.requests.isEmpty)
    }

    @Test func returningFromSettingsRestoresOnlyTheRoute() async {
        app.editDraft("Move down a bit")
        app.stop()
        app.refreshBarHint()
        await app.previewTask?.value
        #expect(app.draftHint?.text == "Return asks Qwen 3.5 2B")
        #expect(app.offeredEdit == nil && app.draft == "Move down a bit")
        #expect(app.barModelLabel([]) == "On Mac · Qwen 3.5 2B")
        app.preferences.useClassifier = true
        app.preferences.classifier = Route(.studio)
        #expect(app.barModelLabel([]) == "Qwen 3.5 2B · LM Studio checks")
        app.preferences.classifier = Route(.openAI)
        #expect(app.barModelLabel(app.preferences.destinations) == "Checks · api.openai.com")
        #expect(app.draftHint?.text == "Return asks Qwen 3.5 2B")
        #expect(pad.observations == 0 && pad.requests.isEmpty)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["BELLYFLOP_TEST_BAR"] == "1"))
    func offscreenEditorTracksTheDestinationAcrossLiveDisconnects() async throws {
        _ = NSApplication.shared
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 508, height: 280),
            styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let view = NSHostingView(rootView: PanelView(app: app))
        view.sizingOptions = []
        window.contentView = view
        func field(showing expected: String) async throws -> NSTextView {
            view.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(100))
            view.layoutSubtreeIfNeeded()
            try #require(!window.isVisible && !window.isKeyWindow)
            let editor = try #require(window.firstResponder as? NSTextView)
            try #require(editor.string.utf8.elementsEqual(expected.utf8))
            try #require(app.draft.utf8.elementsEqual(expected.utf8))
            return editor
        }
        let local = try await field(showing: "")
        let command = "Find: Blue  sky"
        local.insertText(command, replacementRange: local.selectedRange())
        _ = try await field(showing: command)
        app.live = LiveSession.sample(muted: true)
        let live = try await field(showing: "")
        let question = "What changed?"
        live.insertText(question, replacementRange: live.selectedRange())
        _ = try await field(showing: question)
        app.live = nil
        _ = try await field(showing: command)
        app.live = LiveSession.sample(muted: true)
        _ = try await field(showing: question)
        app.live = nil
        let prior = try await field(showing: command)
        app.changeModelKey {}
        // Deliver Return to the old editor before SwiftUI redraws.
        prior.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        _ = try await field(showing: command)
        #expect(pad.steps.isEmpty && pad.requests.isEmpty && pad.observations == 0)
    }

    @Test(
        .enabled(if: ProcessInfo.processInfo.environment["BELLYFLOP_TEST_BAR"] == "1"),
        arguments: ["Open Winslet!", "Open Search"])
    func nativeUndoKeepsTheLaunchTitleRequirementAfterClearing(_ blocked: String) async throws {
        _ = NSApplication.shared
        app.installed = false
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 508, height: 230),
            styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let view = NSHostingView(
            rootView: PanelView(app: app) { [weak window] in window?.firstResponder })
        view.sizingOptions = []
        window.contentView = view
        func settle() async throws {
            view.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(100))
            view.layoutSubtreeIfNeeded()
            try #require(!window.isVisible && !window.isKeyWindow)
        }
        try await settle()
        let editor = try #require(window.firstResponder as? NSTextView)
        editor.insertText("Sort these museum dates", replacementRange: editor.selectedRange())
        try await settle()
        app.submitDraft()
        app.applyEdit(try #require(app.builtIns.first { $0.starter == .open }))
        try await settle()
        editor.insertText(blocked, replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
        try await settle()
        try #require(!app.canSubmitDraft && app.needsExactTitle)
        editor.breakUndoCoalescing()
        editor.insertText("", replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
        try await settle()
        try #require(app.draft.isEmpty)
        let undo = NSSelectorFromString("undo:")
        try #require(window.responds(to: undo) && editor.undoManager?.canUndo == true)
        window.perform(undo, with: nil)
        try await settle()
        try #require(editor.string == blocked && app.draft == blocked)
        #expect(!app.canSubmitDraft && app.needsExactTitle)
        editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        try await settle()
        #expect(pad.steps.isEmpty && pad.observations == 0 && pad.requests.isEmpty)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["BELLYFLOP_TEST_BAR"] == "1"))
    func offscreenFieldAppendsToStarterAndAcceptedSuggestion() async throws {
        // A private window that is never ordered on screen. Edit the field
        // editor itself, without sending an event to the keyboard or workspace.
        _ = NSApplication.shared
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 508, height: 150),
            styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let view = NSHostingView(
            rootView: PanelView(app: app) { [weak window] in window?.firstResponder })
        view.sizingOptions = []
        window.contentView = view
        app.focus = { [weak app] in app?.focusID += 1 }
        func settle() async throws {
            view.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(75))
            view.layoutSubtreeIfNeeded()
            try #require(!window.isVisible && !window.isKeyWindow)
        }
        try await settle()
        let editor = try #require(window.firstResponder as? NSTextView)
        app.prepare(.type)
        try await settle()
        print("Offscreen Type caret", editor.selectedRange())
        #expect(editor.string == "Type ")
        editor.insertText("Hello", replacementRange: editor.selectedRange())
        try await settle()
        #expect(app.draft == "Type Hello")
        editor.insertText(
            "Move down a bit", replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
        try await settle()
        await app.previewTask?.value
        let proposal = try #require(app.offeredEdit)
        app.applyEdit(proposal)
        try await settle()
        print("Offscreen accepted caret", editor.selectedRange())
        #expect(editor.string == "Scroll down")
        editor.insertText(" now", replacementRange: editor.selectedRange())
        try await settle()
        #expect(app.draft == "Scroll down now" && app.offeredEdit == nil)

        app.installed = false
        let original = "  Explain tomorrow’s itinerary  "
        editor.insertText(original, replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
        editor.setSelectedRange(NSRange(location: 9, length: 0))
        try await settle()
        app.submitDraft()
        try await settle()
        #expect(editor.string == original && editor.selectedRange() == NSRange(location: 9, length: 0))
        let find = try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 1,
                windowNumber: window.windowNumber, context: nil, characters: "3",
                charactersIgnoringModifiers: "3", isARepeat: false, keyCode: UInt16(kVK_ANSI_3)))
        try #require(view.performKeyEquivalent(with: find))
        try await settle()
        #expect(editor.string == "Find: " && editor.selectedRange() == NSRange(location: 6, length: 0))
        editor.insertText("Café", replacementRange: editor.selectedRange())
        try await settle()
        #expect(editor.string == "Find: Café")
        let undo = try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 2,
                windowNumber: window.windowNumber, context: nil, characters: "0",
                charactersIgnoringModifiers: "0", isARepeat: false, keyCode: UInt16(kVK_ANSI_0)))
        try #require(view.performKeyEquivalent(with: undo))
        try await settle()
        #expect(editor.string == original && app.draft == original)
        for digit in [2, 3] {
            let key = try #require(
                NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [.command, .option], timestamp: 3,
                    windowNumber: window.windowNumber, context: nil, characters: String(digit),
                    charactersIgnoringModifiers: String(digit), isARepeat: false,
                    keyCode: UInt16(digit == 2 ? kVK_ANSI_2 : kVK_ANSI_3)))
            editor.setSelectedRange(NSRange(location: 0, length: original.utf16.count))
            try await settle()
            _ = view.performKeyEquivalent(with: key)
            try #require(app.draft == original)
            editor.setSelectedRange((original as NSString).range(of: "tomorrow’s"))
            try await settle()
            try #require(view.performKeyEquivalent(with: key))
            try await settle()
            let prefix = digit == 2 ? "Type " : "Find: "
            #expect(editor.string == prefix + "tomorrow’s")
            try #require(view.performKeyEquivalent(with: undo))
            try await settle()
            _ = view.performKeyEquivalent(with: key)
            #expect(app.draft.utf8.elementsEqual(original.utf8) && !app.builtIns.isEmpty)
        }
        #expect(pad.observations == 0 && pad.requests.isEmpty)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["BELLYFLOP_TEST_BAR"] == "1"))
    func rejectLaunchAndTypeOnlyTheNewSelection() async throws {
        _ = NSApplication.shared
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 508, height: 300),
            styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let view = NSHostingView(
            rootView: PanelView(app: app) { [weak window] in window?.firstResponder }
                .environment(\.accessibilityEnabled, true))
        view.sizingOptions = []
        app.installed = false
        app.focus = { [weak app] in app?.focusID += 1 }
        window.contentView = view
        func button(_ name: String) -> AnyObject? {
            (view.accessibilityChildren() ?? []).map { $0 as AnyObject }.first {
                ($0.accessibilityTitle?() ?? $0.accessibilityLabel?()) == name
            }
        }
        func waitForPanel(line: Int = #line, _ ready: () -> Bool) async throws {
            let deadline = ContinuousClock.now + .seconds(2)
            repeat {
                view.layoutSubtreeIfNeeded()
                if ready() { return }
                try await Task.sleep(for: .milliseconds(6))
            } while ContinuousClock.now < deadline
            let labels = (view.accessibilityChildren() ?? []).compactMap { item -> String? in
                let button = item as AnyObject
                return button.accessibilityTitle?() ?? button.accessibilityLabel?()
            }
            try #require(ready(), "Panel at line \(line) displayed \(labels)")
        }
        try await waitForPanel { window.firstResponder is NSTextView }
        let original = "Bring up Calendar"
        let field = try #require(window.firstResponder as? NSTextView)
        field.insertText(original, replacementRange: field.selectedRange())
        let start = ContinuousClock.now
        field.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        try await waitForPanel {
            button("Use “Open Calendar”") != nil && button(AppModel.Starter.type.rawValue) != nil
                && window.firstResponder is NSTextView
        }
        let presented = ContinuousClock.now
        let editor = try #require(window.firstResponder as? NSTextView)
        try #require(editor.string == original && app.draft == original)
        editor.setSelectedRange((original as NSString).range(of: "Bring"))
        try await waitForPanel { button("Type selected text") != nil }
        let old = try #require(button("Type selected text"))
        editor.setSelectedRange((original as NSString).range(of: "Calendar"))
        try await waitForPanel { button("Type selected text") !== old && button("Type selected text") != nil }
        _ = old.accessibilityPerformPress?()
        try #require(app.draft == original)
        try #require(button("Type selected text")?.accessibilityPerformPress?() == true)
        try await waitForPanel { editor.string == "Type Calendar" && button("Send") != nil }
        try #require(pad.steps.isEmpty && pad.requests.isEmpty && pad.observations == 0)
        let send = ContinuousClock.now
        try #require(button("Send")?.accessibilityPerformPress?() == true)
        guard case .approval(let request) = try await next() else {
            Issue.record("Expected a fresh typing approval")
            return
        }
        try #require(request.detail == Action.type("Calendar").summary && pad.steps.isEmpty)
        try await waitForPanel { button(request.button) != nil }
        let review = ContinuousClock.now
        try #require(button(request.button)?.accessibilityPerformPress?() == true)
        #expect(try await next() == .done("Typed the requested text."))
        print(
            "Hidden panel · choices", start.duration(to: presented), "review", send.duration(to: review),
            "delivery", review.duration(to: .now))
        #expect(!window.isVisible && !window.isKeyWindow)
        #expect(pad.steps == [.type("Calendar")] && pad.requests.isEmpty)
    }

    @Test func ambiguousFindControlExplainsBothChoicesWithoutReadingTheScreen() async throws {
        app.installed = false
        app.preferences.useClassifier = true
        app.editDraft("Open the search bar")
        await app.previewTask?.value
        let hint = try #require(app.draftHint)
        #expect(hint.text.contains("Find on page") && hint.text.contains("quotes"))
        app.submitDraft()
        #expect(try await next() == .done(hint.text))
        #expect(pad.observations == 0 && pad.steps.isEmpty && pad.requests.isEmpty)
    }

    @Test func selectedArgumentsRequireWholeCharactersAndPreserveBytes() {
        let word = "🍣e\u{301}"
        app.draft = "a \(word) b"
        let valid = (app.draft as NSString).range(of: word)
        #expect(app.selectedArgument(valid)?.utf8.elementsEqual(word.utf8) == true)
        for offset in 0..<valid.length {
            #expect(app.selectedArgument(NSRange(location: valid.location + offset, length: 1)) == nil)
        }
        #expect(app.selectedArgument(NSRange(location: 1, length: valid.length + 1)) == nil)
    }
}
