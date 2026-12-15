import Testing

@testable import Flight

@MainActor
@Suite("Ordered requests", .timeLimit(.minutes(1)))
struct SequenceTests {
    private let select = #"{"action":"click","x":120,"y":320}"#
    private let save = #"{"action":"click","x":500,"y":800}"#
    private let success = #"{"action":"answer","text":"Saved as PDF"}"#

    @Test(arguments: [
        #"{"action":"answer","text":"Saved as PDF"}"#,
        #"{"action":"pointer","x":500,"y":800,"text":"Save"}"#,
        #"{"action":"clear"}"#,
    ])
    func cannotSkipTheLastClick(earlyExit: String) async throws {
        let f = FlightFixture([select, earlyExit])
        f.settings.sight = .text
        f.mac.labels = "[120,320] PDF\n[500,800] Save"
        let check = try await f.approval("Select PDF, then click Save")
        f.runner.approve(check)
        #expect(try await f.failure().contains("stopped"))
        #expect(f.mac.actions == [.click(Point(120, 320), count: 1, right: false)])
        #expect(f.model.requests.last?.prompt.contains("click Save") == true)
        #expect(!f.runner.history.contains { $0.contains("Saved as PDF") })
    }

    @Test func politeRequestStillRejectsAnEarlyAnswer() async throws {
        let f = FlightFixture([success])
        #expect(try await f.failure("Please select PDF, then click Save").contains("stopped"))
        #expect(f.mac.actions.isEmpty)
    }

    @Test(arguments: ["click", "doubleClick", "rightClick"])
    func aLaterNamedTargetCannotJumpTheQueue(_ gesture: String) async throws {
        let f = FlightFixture([#"{"action":"\#(gesture)","x":500,"y":800}"#, #"{"verdict":"allow"}"#])
        f.settings.classifier = true
        f.settings.sight = .text
        f.mac.labels = "[120,320] PDF\n[500,800] Save"
        defer { f.runner.stop() }
        #expect(try await f.failure("Select PDF, then click Save").contains("order"))
        #expect(f.model.requests.map(\.review) == [false])
        #expect(f.mac.actions.isEmpty && f.yielded == 0)
    }

    @Test func onlyASingleLeftClickCompletesTheNamedClick() {
        var plan = Instructions("Click PDF, then click Save")
        let point = Point(120, 320)
        plan.didPerform(.click(point, count: 2, right: false), near: "PDF")
        plan.didPerform(.click(point, count: 1, right: true), near: "PDF")
        #expect(plan.remaining.count == 2)
        plan.didPerform(.click(point, count: 1, right: false), near: "PDF")
        #expect(plan.remaining == ["click Save"])
    }

    @Test func fullStopsInLabelsAndAdditionalSteps() {
        var plan = Instructions("Select Dr. Smith, then click Save. Press Return.")
        plan.didPerform(.click(Point(50, 50), count: 1, right: false), near: "Dr. Smith")
        plan.didPerform(.click(Point(80, 80), count: 1, right: false), near: "Save")
        #expect(plan.remaining == ["Press Return."])
        plan.didPerform(.key("return"), near: "")
        #expect(plan.remaining.isEmpty)
    }

    @Test func canCheckTheResultAfterBothInputs() async throws {
        let f = FlightFixture([select, save, success])
        f.settings.sight = .text
        f.mac.beforeFrame = { [weak mac = f.mac] in
            guard let mac else { return }
            mac.labels = mac.actions.count == 2 ? "[1,1] Saved as PDF" : "[120,320] PDF\n[500,800] Save"
        }
        let first = try await f.approval("Select PDF, then click Save. Once saved, report the format.")
        f.runner.approve(first)
        let second = try await f.approval()
        #expect(second.point == Point(500, 800))
        f.runner.approve(second)
        #expect(try await f.next() == .done("Saved as PDF"))
        #expect(f.mac.actions.count == 2 && f.mac.captures.count == 3)
        #expect(f.model.requests.last?.prompt.contains("[1,1] Saved as PDF") == true)
    }

    @Test func aSimilarNameDoesNotProveTheRightAction() {
        var plan = Instructions("Click Return, then click Notes")
        plan.didPerform(.key("return"), near: "")
        #expect(plan.remaining.count == 2)
        plan.didPerform(.click(Point(50, 50), count: 1, right: false), near: "Return")
        plan.didPerform(.open("Notes"), near: "")
        #expect(plan.remaining == ["click Notes"])
    }

    @Test(arguments: [
        ("Press Return", Action.key("enter")),
        ("Press Enter", .key("return")),
        ("Press Delete", .key("backspace")),
        ("Press Backspace", .key("delete")),
        ("Press Command Shift F", .key("shift+cmd+f")),
        ("Press Control Option Return", .key("alt+ctrl+enter")),
        ("Open Calculator on my computer", .open("Calculator")),
        ("Please launch the Notes on my computer.", .open("notes")),
    ])
    func equivalentInputsRespectOrder(_ step: String, _ equivalent: Action) throws {
        var plan = Instructions("Press Tab, then \(step)")
        #expect(throws: FlightError.self) { try plan.checkNext(equivalent) }
        plan.didPerform(.key("tab"), near: "")
        try plan.checkNext(equivalent)
        plan.didPerform(equivalent, near: "")
        #expect(plan.remaining.isEmpty)
    }

    @Test func differentAppsAndShortcutsDoNotAdvance() {
        var plan = Instructions("Open the Calculator on my computer, then press Control Option Return")
        plan.didPerform(.open("Calendar"), near: "")
        #expect(plan.remaining.count == 2)
        plan.didPerform(.open("Calculator"), near: "")
        for chord in ["alt+enter", "cmd+alt+enter", "ctrl+alt+tab", "ctrl+control+option+enter"] {
            plan.didPerform(.key(chord), near: "")
            #expect(plan.remaining == ["press Control Option Return"], "\(chord)")
        }
    }

    @Test func aFinishedSequenceCanOnlyVerifyOrClarify() throws {
        var plan = Instructions("Launch Notes, then press command f")
        plan.didPerform(.open("Notes"), near: "")
        plan.didPerform(.key("cmd+f"), near: "")
        #expect(plan.remaining.isEmpty)
        try plan.checkNext(.ask("Did the field open?"))
        try plan.checkNext(.wait(200))
        try plan.checkNext(.answer("The search field is open."))
        #expect(throws: FlightError.self) { try plan.checkNext(.key("return")) }
    }

    @Test func clarificationAndGuideAreStillAvailable() async throws {
        let f = FlightFixture([
            #"{"action":"ask","text":"Which format?"}"#,
            #"{"action":"answer","text":"Choose PDF and select Save."}"#,
        ])
        #expect(try await f.next("Select PDF, then click Save") == .done("Which format?"))
        f.settings.mode = .guide
        #expect(try await f.next("Select PDF, then click Save") == .done("Choose PDF and select Save."))
        #expect(f.mac.actions.isEmpty)
    }

    @Test func waitCannotResetSingleUseEdit() async throws {
        let type = #"{"action":"type","text":"Winter"}"#
        let f = FlightFixture([type, #"{"action":"wait","amount":100}"#, type])
        f.settings.sight = .text
        f.mac.labels = "[10,10] Title"
        f.mac.beforeFrame = { [weak mac = f.mac] in
            if mac?.actions.count == 1 { mac?.labels = "[10,10] Title Winter" }
        }
        let edit = try await f.approval("Enter Winter in the title field once")
        f.runner.approve(edit)
        #expect(try await f.failure().contains("repeat"))
        #expect(f.mac.actions == [.type("Winter")])
        let fresh = try await f.approval("Type Winter")
        #expect(fresh.id != edit.id)
        f.runner.stop()
    }
}
