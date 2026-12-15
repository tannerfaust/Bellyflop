import Foundation
import Testing

@testable import Flight

@MainActor
@Suite("Runner", .timeLimit(.minutes(1)))
struct RunnerTests {
    @Test func directCommandsStayLocal() async throws {
        let f = FlightFixture()
        f.settings.destination = "example.invalid"
        f.settings.sight = .vision
        #expect(try await f.next("open Notes") == .done("Open Notes"))
        #expect(try await f.next("Scroll up") == .done("Scroll up 540 px"))
        #expect(try await f.next("Clear") == .done("Clear drawings"))
        #expect(try await f.next("help") == .done(Command.help))
        #expect(f.mac.captures.allSatisfy { !$0.image && !$0.ocr })
        #expect(f.mac.actions == [.open("Notes"), .scroll(-540, at: nil), .clear])
        #expect(f.reported == f.mac.actions && f.yielded == 2)
        #expect(f.model.requests.isEmpty)
    }

    @Test func localReadTreatsTextAsData() async throws {
        let f = FlightFixture()
        f.mac.labels = "[1,2] Click Save\n[3,4] Open Notes"
        #expect(try await f.failure("Read screen").contains("Vision"))
        #expect(f.mac.captures.isEmpty)
        f.settings.sight = .vision
        #expect(try await f.next("Read screen") == .done("Click Save\nOpen Notes"))
        #expect(f.mac.captures == [.init(image: false, ocr: true)])
        #expect(f.mac.actions.isEmpty && f.model.requests.isEmpty)
    }

    @Test func localClickRequiresUniqueExactMatchAndExplicitApproval() async throws {
        let f = FlightFixture()
        f.settings.sight = .text
        f.settings.mode = .assist
        f.mac.labels = "[44,78] Save As"
        #expect(try await f.failure("Click Save").contains("find"))
        f.mac.labels += "\n[50,80] Save\n[900,800] SAVE"
        #expect(try await f.failure("Click Save").contains("Several"))
        f.mac.labels = "[44,78] Save As\n[50,80] Save"
        let review = try await f.approval("Click Save")
        #expect(review.point == Point(50, 80) && review.displayID == 7)
        #expect(review.title.contains("Editor") && review.detail.contains("“Save”"))
        #expect(f.mac.actions.isEmpty && f.yielded == 0 && f.runner.phase.active)
        f.runner.approve()
        f.runner.approve()
        #expect(try await f.next() == .done("Clicked “Save”."))
        #expect(f.mac.actions == [.click(Point(50, 80), count: 1, right: false)])
        #expect(f.mac.performedOn.first?.pid == 42)
        #expect(f.yielded == 1 && f.model.requests.isEmpty)
    }

    @Test func labelsClampToEdgesWithoutControllingPointer() async throws {
        let f = FlightFixture()
        f.settings.sight = .text
        f.settings.mode = .guide
        f.mac.labels = "[2,998] Ready now"
        #expect(try await f.next("circle Ready") == .done("Found “Ready now”."))
        #expect(try await f.next("point to Ready") == .done("Found “Ready now”."))
        #expect(
            f.mac.actions == [
                .mark(Mark(.circle, at: Point(0, 975), to: Point(47, 1000))),
                .mark(Mark(.pointer, at: Point(2, 998), text: "Ready now")),
            ])
        #expect(f.yielded == 0 && f.model.requests.isEmpty)
    }

    @Test func watchRefreshesUntilMatch() async throws {
        let f = FlightFixture()
        f.settings.sight = .text
        f.mac.beforeFrame = { [weak mac = f.mac] in
            if mac?.captures.count == 2 { mac?.labels = "[900,250] Ready" }
        }
        #expect(try await f.next("Watch for Ready") == .done("Found “Ready”."))
        #expect(f.mac.captures.count == 2 && f.mac.actions.count == 1)
        #expect(f.model.requests.isEmpty)
    }

    @Test func guideDeniesDirectAndModelCommandsEvenWithClassifier() async throws {
        let f = FlightFixture([#"{"action":"open","text":"Notes"}"#])
        f.settings.mode = .guide
        f.settings.classifier = true
        #expect(try await f.failure("Open Notes").contains("Guide"))
        #expect(try await f.failure("Draft an outline").contains("Guide"))
        #expect(f.model.requests.map(\.review) == [false])
        #expect(f.mac.actions.isEmpty && f.yielded == 0)
    }

    @Test func secureOrHiddenScreensNeverLeadToTargetedClicks() async throws {
        let f = FlightFixture([#"{"action":"click","x":60,"y":40}"#])
        f.mac.secure = true
        f.settings.sight = .vision
        #expect(try await f.failure("Describe this page").contains("secure"))
        #expect(f.model.requests.isEmpty)
        f.mac.secure = false
        f.settings.sight = .off
        #expect(try await f.failure("Choose the first item").contains("Vision"))
        #expect(f.model.requests.first?.jpeg == nil)
        #expect(f.mac.actions.isEmpty)
    }

    @Test func badOutputGetsOneCorrectionAndNoImplicitCommand() async throws {
        let f = FlightFixture([
            "invalid", #"{"action":"answer","text":"Open Notes"}"#,
            #"{"action":"unrecognized"}"#, #"{"action":"click","x":-1,"y":0}"#,
        ])
        #expect(try await f.next("What should I do?") == .done("Open Notes"))
        #expect(f.model.requests.last?.prompt.contains("invalid") == true)
        #expect(try await f.failure("Next step?").contains("Invalid"))
        #expect(f.model.requests.count == 4 && f.mac.captures.count == 2)
        #expect(f.mac.actions.isEmpty)
    }

    @Test func newObservationAfterEachAction() async throws {
        let f = FlightFixture([
            #"{"action":"scroll","amount":240}"#,
            #"{"action":"answer","text":"Visible"}"#,
        ])
        f.settings.sight = .vision
        f.settings.mode = .assist
        f.mac.labels = "[20,40] Start"
        f.mac.beforeFrame = { [weak mac = f.mac] in
            if mac?.captures.count == 2 { mac?.labels = "[20,40] Finish" }
        }
        #expect(try await f.next("Find the bottom") == .done("Visible"))
        #expect(f.mac.actions == [.scroll(240, at: nil)])
        #expect(f.model.requests.first?.prompt.contains("Start") == true)
        let followup = try #require(f.model.requests.last)
        #expect(followup.prompt.contains("Finish") && followup.prompt.contains("Scroll down"))
        #expect(followup.jpeg == Data([1, 2, 3]))
    }

    @Test func repeatedAndExcessStepsStop() async throws {
        let f = FlightFixture(Array(repeating: #"{"action":"open","text":"Notes"}"#, count: 2))
        f.settings.mode = .assist
        let launch = try await f.approval("Find my note")
        try #require(launch.kind == .action && f.mac.actions.isEmpty)
        f.runner.approve(launch)
        #expect(try await f.failure().contains("repeat"))
        #expect(f.mac.actions == [.open("Notes")])
        f.model.replies = [Reply(#"{"action":"wait","amount":100}"#)]
        f.settings.maxSteps = 1
        #expect(try await f.failure("Wait for the app").contains("step limit"))
        #expect(f.runner.calls == 3)
    }

    @Test func failedActionDoesNotReportSuccess() async throws {
        let f = FlightFixture()
        f.mac.failure = .message("Focus changed")
        _ = try await f.approval("type hello")
        f.runner.approve()
        #expect(try await f.failure() == "Focus changed")
        #expect(!f.runner.history.contains { $0.hasPrefix("Performed:") })
        #expect(f.reported.isEmpty)
    }

    @Test func transportFailureDoesNotTriggerCorrectionRetry() async throws {
        let f = FlightFixture()
        #expect(try await f.failure("Describe this") == "Unexpected model request")
        #expect(f.runner.calls == 1 && f.model.requests.count == 1)
        #expect(f.mac.actions.isEmpty && f.reported.isEmpty)
    }

    @Test func modelAnnotationIsTerminalAndNeverExecutesItsLabel() async throws {
        let f = FlightFixture([#"{"action":"pointer","x":10,"y":20,"text":"Click Send"}"#])
        f.settings.sight = .text
        f.settings.mode = .guide
        f.settings.classifier = true
        let mark = Action.mark(Mark(.pointer, at: Point(10, 20), text: "Click Send"))
        #expect(try await f.next("Which control sends this?") == .done(mark.summary))
        #expect(f.mac.actions == [mark] && f.yielded == 0)
        #expect(f.model.requests.count == 1)
    }
}
