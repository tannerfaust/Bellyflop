import Testing

@testable import Flight

extension FlightFixture {
    fileprivate func finishTurn(_ goal: String? = nil) async throws {
        let phase = try await next(goal)
        guard case .done = phase else {
            throw FlightError.message("Expected a completed turn, got \(phase)")
        }
    }
}

/// Derive each screen from inputs the simulated computer received, independently of the runner's reports.
private struct ExportSheet {
    var format: String?
    var saved: [String] = []

    init(_ actions: [Action]) {
        for action in actions {
            switch action {
            case .click(Point(120, 320), 1, false): format = "PDF"
            case .click(Point(360, 320), 1, false): format = "CSV"
            case .click(Point(500, 800), 1, false):
                if let format { saved.append(format) }
            default: Issue.record("Unexpected export input \(action)")
            }
        }
    }

    var labels: String {
        if let file = saved.last { return "[80,90] Report.\(file)" }
        let choices = "[120,320] PDF\n[360,320] CSV"
        guard let format else { return choices }
        return choices + "\n[80,90] Selected \(format)\n[500,800] Save"
    }
}

@MainActor
@Suite("Offline interactions", .timeLimit(.minutes(1)))
struct InteractionTests {
    private let pdf = #"{"action":"click","x":120,"y":320}"#
    private let csv = #"{"action":"click","x":360,"y":320}"#
    private let save = #"{"action":"click","x":500,"y":800}"#
    private let allow = #"{"verdict":"allow"}"#

    private func exportFixture(_ replies: [String]) -> FlightFixture {
        let f = FlightFixture(replies)
        f.settings.sight = .text
        f.mac.beforeFrame = { [weak mac = f.mac] in
            guard let mac else { return }
            mac.labels = ExportSheet(mac.actions).labels
        }
        return f
    }

    // The same two inputs can lead to opposite results. Neither screenshot
    // nor a model answer proves that the application wrote a file.
    @Test(arguments: ["Report.PDF", "Save failed. Disk full."])
    func modelReportIsUnverifiedAfterInput(_ outcome: String) async throws {
        let f = exportFixture([pdf, save, #"{"action":"answer","text":"Saved as PDF"}"#])
        defer { f.runner.stop() }
        f.mac.beforeFrame = { [weak mac = f.mac] in
            guard let mac else { return }
            mac.labels = mac.actions.count < 2 ? ExportSheet(mac.actions).labels : "[80,90] " + outcome
        }
        let select = try await f.approval("Select PDF, then click Save")
        f.runner.approve(select)
        let confirm = try await f.approval()
        f.runner.approve(confirm)
        try await f.finishTurn()
        #expect(f.model.requests.last?.prompt.contains(outcome) == true)
        #expect(f.runner.resultKind == .unverifiedReport)
        #expect(f.runner.history.last == "Unverified model report: Saved as PDF")
        #expect(f.mac.actions.count == 2 && f.runner.calls == 3)
        try await f.finishTurn("2+2")
        #expect(f.runner.resultKind == .reply)
        #expect(f.runner.history.last == "Bellyflop: 4")
    }

    @Test func redirectAfterClarificationSavesOnlyTheRevisedFormat() async throws {
        let f = exportFixture([
            #"{"action":"ask","text":"Which format?"}"#,
            csv, save, pdf, save, #"{"action":"answer","text":"Exported"}"#,
        ])
        defer { f.runner.stop() }
        let goal = "Select the export format, then click Save"
        try await f.finishTurn(goal)
        #expect(f.mac.actions.isEmpty && f.runner.calls == 1)
        #expect(f.runner.resultKind == .clarification)
        #expect(f.runner.history.last == "Model question: Which format?")
        let chooseCSV = try await f.approval("Select CSV, then click Save")
        let followUp = try #require(f.model.requests.last)
        #expect(followUp.prompt.contains(goal) && followUp.prompt.contains("Which format?"))
        f.runner.approve(chooseCSV)
        let oldSave = try await f.approval()

        // Speech starts after approval, before the suspended task can post input.
        f.runner.approve(oldSave)
        f.runner.pause(forSpeech: true)
        try #require(try await f.next() == .paused)
        #expect(!f.runner.canResume)
        let choosePDF = try await f.approval("Select PDF, then click Save")
        #expect(f.model.requests.last?.prompt.contains("Selected CSV") == true)
        f.runner.approve(choosePDF)
        let newSave = try await f.approval()
        #expect(oldSave.point == Point(500, 800) && oldSave.point == newSave.point)
        #expect(oldSave.id != newSave.id)
        f.runner.approve(oldSave)
        #expect(f.runner.phase == .approval(newSave) && f.mac.actions.count == 2)
        #expect(f.model.requests.last?.prompt.contains("Selected PDF") == true)
        f.runner.approve(newSave)
        try await f.finishTurn()
        #expect(ExportSheet(f.mac.actions).saved == ["PDF"])
        #expect(f.mac.performedOn.last?.text.contains("Selected PDF") == true)
        #expect(f.model.requests.last?.prompt.contains("Report.PDF") == true)
        #expect(f.mac.actions == f.reported && f.yielded == 3)
        #expect(f.model.replies.isEmpty)
    }

    @Test(arguments: [#"{"verdict":"block"}"#, #"{"verdict":"allow","verdict":"block"}"#])
    func classifierCanVetoSaveAfterApprovedSelection(_ verdict: String) async throws {
        let f = exportFixture([pdf, allow, save, verdict])
        f.settings.classifier = true
        defer { f.runner.stop() }
        let selection = try await f.approval("Select PDF, then click Save")
        #expect(selection.kind == .action && f.mac.actions.isEmpty)
        f.runner.approve(selection)
        _ = try await f.failure()
        #expect(f.model.requests.map(\.review) == [false, true, false, true])
        let sheet = ExportSheet(f.mac.actions)
        #expect(sheet.format == "PDF" && sheet.saved.isEmpty)
        #expect(f.mac.actions == f.reported && f.yielded == 1)
        #expect(f.runner.history.filter { $0.hasPrefix("Performed:") }.count == 1)
    }

    @Test func stopWithdrawsPendingBudgetForClassifier() async throws {
        let f = exportFixture([pdf, allow])
        f.settings.classifier = true
        f.settings.maxCalls = 2
        defer { f.runner.stop() }
        let budget = try await f.approval("Select PDF, then click Save")
        try #require(budget.kind == .budget)
        try #require(try await f.next("Stop") == .idle)
        f.runner.approve(budget)
        let fresh = try await f.approval("Which formats are available?")
        #expect(fresh.kind == .budget && fresh.id != budget.id)
        #expect(f.model.requests.map(\.review) == [false] && f.runner.calls == 1)
        #expect(f.mac.captures.count == 1 && f.mac.actions.isEmpty && f.yielded == 0)
    }

    @Test func repeatedEditStopsBeforeReviewButUserCanRequestItAgain() async throws {
        let text = "Stop, then click Save"
        let type = #"{"action":"type","text":"\#(text)"}"#
        let f = FlightFixture([type, allow, type, allow, #"{"action":"answer","text":"Two edits"}"#])
        f.settings.classifier = true
        f.settings.sight = .text
        f.mac.labels = "[80,90] Example sentence\n[80,180] \(text)"
        defer { f.runner.stop() }
        let first = try await f.approval("Copy the example sentence into the current field")
        f.runner.approve(first)
        _ = try await f.failure()
        #expect(f.model.requests.map(\.review) == [false, true, false])
        #expect(f.mac.actions == [.type(text)])

        f.mac.labels = ""
        let second = try await f.approval("Please type \(text)")
        #expect(second.id != first.id && f.mac.actions.count == 1)
        f.runner.approve(second)
        try await f.finishTurn()
        #expect(f.mac.actions == [.type(text), .type(text)])
        #expect(f.runner.history.filter { $0.hasPrefix("Performed:") }.count == 2)
        #expect(!f.runner.history.contains { $0.contains(text) })
        try await f.finishTurn("How many edits were performed?")
        #expect(f.model.requests.map(\.review) == [false, true, false, true, false])
        let last = try #require(f.model.requests.last)
        #expect(!last.prompt.contains(text) && last.prompt.contains("Typed text"))
    }

    @Test func correctionAfterBudgetPauseUsesTheMovedTargetInGuide() async throws {
        let f = FlightFixture([
            #"{"action":"pointer","x":120}"#,
            #"{"action":"pointer","x":500,"y":800,"text":"Save"}"#,
        ])
        f.settings.mode = .guide
        f.settings.sight = .text
        f.settings.maxCalls = 2
        f.mac.labels = "[120,320] Save"
        let budget = try await f.approval("Where can I save this report?")
        #expect(budget.kind == .budget && f.mac.actions.isEmpty)
        #expect(f.model.requests.first?.prompt.contains(f.mac.labels) == true)
        f.mac.labels = "[120,320] Discard\n[500,800] Save"
        f.runner.approve(budget)
        try await f.finishTurn()
        let retry = try #require(f.model.requests.last)
        #expect(retry.prompt.contains(f.mac.labels) && !retry.prompt.contains("[120,320] Save"))
        #expect(f.mac.performedOn.map(\.text) == [f.mac.labels])
        #expect(f.mac.captures.count == 2)
        #expect(try await f.failure("Click Save").contains("Guide"))
        #expect(f.mac.actions == [.mark(Mark(.pointer, at: Point(500, 800), text: "Save"))])
        #expect(f.mac.captures.count == 2)
        #expect(f.yielded == 0 && f.runner.calls == 2)
    }
}
