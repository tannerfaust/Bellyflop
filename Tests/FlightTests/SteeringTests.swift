import Foundation
import Testing

@testable import Flight

@MainActor
@Suite("Steering and drawings", .timeLimit(.minutes(1)))
struct SteeringTests {
    @Test func correctionStartsBeforeSpeechFinishes() async throws {
        let f = FlightFixture()
        let pending = try await f.approval("Type draft")
        f.runner.pause(forSpeech: true)
        #expect(try await f.next() == .paused)
        f.runner.approve(pending)
        #expect(f.mac.actions.isEmpty && f.runner.canResume)
        f.runner.resume(settings: f.settings)
        let new = try await f.approval()
        #expect(new.id != pending.id)
        #expect(f.mac.captures.count == 2)
        f.runner.approve(pending)
        #expect(f.mac.actions.isEmpty)
        f.runner.approve(new)
        #expect(try await f.next() == .done("Typed the requested text."))
        #expect(f.mac.actions == [.type("draft")])
    }

    @Test func resumeNeverRepeatsACompletedInput() async throws {
        let f = FlightFixture([#"{"action":"type","text":"one"}"#])
        let check = try await f.approval("Write my response")
        f.runner.onAction = { [weak runner = f.runner] _ in runner?.pause() }
        f.runner.approve(check)
        #expect(try await f.next() == .paused)
        #expect(!f.runner.canResume)
        f.runner.resume(settings: f.settings)
        #expect(f.runner.phase == .paused && f.mac.actions == [.type("one")])
    }

    @Test func newCommandDropsPreviousObservationBeforeConsent() async throws {
        let f = FlightFixture()
        f.settings.sight = .vision
        f.settings.destination = "example.invalid"
        f.mac.labels = "[330,200] File"
        let first = try await f.approval("Click File")
        #expect(first.kind == .action)
        let sharing = try await f.approval("Describe what you see")
        #expect(sharing.kind == .sharing)
        #expect(f.mac.endedAt.last == 1 && f.mac.captures.count == 1)
        f.runner.stop()
    }

    @Test func missingLabelDropsLocalFrameBeforeHostedFallback() async throws {
        let f = FlightFixture([#"{"action":"answer","text":"Try the menu."}"#])
        f.settings.sight = .vision
        f.settings.destination = "example.invalid"
        let share = try await f.approval("Circle the red icon")
        #expect(share.kind == .sharing && f.mac.endedAt.last == 1)
        #expect(f.model.requests.isEmpty)
        f.runner.approve(share)
        #expect(try await f.next() == .done("Try the menu."))
        #expect(f.mac.captures.map(\.image) == [false, true])
    }

    @Test func budgetPauseIsDistinctFromReviewOrSharing() async throws {
        let f = FlightFixture([#"{"action":"answer","text":"One"}"#, #"{"action":"answer","text":"Two"}"#])
        f.settings.maxCalls = 2
        #expect(try await f.next("First") == .done("One"))
        let pause = try await f.approval("Second")
        #expect(pause.kind == .budget)
        f.runner.pause(forSpeech: true)
        #expect(f.runner.phase == .approval(pause))
        f.runner.approve(pause)
        #expect(try await f.next() == .done("Two"))
    }

    @Test func editCommandsStayLocalAndDoNotCapture() async throws {
        let f = FlightFixture()
        f.settings.mode = .guide
        f.settings.sight = .vision
        f.settings.destination = "example.invalid"
        for text in [
            "Make the text larger.", "Please change the background to blue", "Make it #eac703",
            "Remove last drawing",
        ] {
            guard case .done = try await f.next(text) else {
                Issue.record("Edit failed")
                return
            }
        }
        #expect(
            f.mac.edits == [
                .size(larger: true), .style(color: nil, background: "blue"),
                .style(color: "#eac703", background: nil), .remove,
            ])
        #expect(f.mac.captures.isEmpty && f.mac.actions.isEmpty && f.model.requests.isEmpty)
        #expect(Command.parse("Type make it larger") == .act(.type("make it larger")))
        #expect(Command.parse("Make the text blue and publish it") == .model)
    }

    @Test func sketchesOnlyContainValidatedMarks() async throws {
        let valid =
            #"{"action":"sketch","text":"Two controls","marks":[{"action":"circle","x":1,"y":2},{"action":"pointer","x":640,"y":330,"text":"Save"}]}"#
        let f = FlightFixture([valid])
        f.settings.mode = .guide
        #expect(try await f.next("Draw both controls") == .done("Two controls"))
        #expect(f.mac.actions.count == 2 && f.mac.actions.allSatisfy { !$0.controlsMac })
        #expect(f.yielded == 0 && f.runner.calls == 1)
        for s in [
            valid.replacingOccurrences(of: "pointer", with: "click"),
            valid.replacingOccurrences(of: "pointer", with: "sketch"),
            valid.replacingOccurrences(of: "330", with: "1001"),
            #"{"action":"sketch","marks":[]}"#,
            #"{"action":"sketch","marks":[{"action":"type","text":"bad","x":0,"y":0}]}"#,
            #"{"action":"sketch","marks":[{"action":"line","x":0,"y":0}]}"#,
        ] {
            #expect(throws: (any Error).self) { try Planner.decode(s) }
        }
    }

    @Test func watchUntilUsesNewFramesAndNeverOperatesApps() async throws {
        let f = FlightFixture([
            #"{"text":"Loading","action":"wait"}"#, #"{"action":"answer","text":"It finished."}"#,
        ])
        f.settings.sight = .vision
        f.mac.beforeFrame = { [weak mac = f.mac] in
            mac?.labels = mac?.captures.count == 1 ? "Loading" : "Complete"
        }
        #expect(try await f.next("Watch until the download finishes") == .done("It finished."))
        #expect(f.model.requests.count == 2)
        #expect(f.model.requests.first?.prompt.contains("Loading") == true)
        #expect(f.model.requests.last?.prompt.contains("Complete") == true)
        #expect(f.mac.actions.isEmpty && f.yielded == 0)
        f.model.replies = [Reply(#"{"action":"click","x":33,"y":50}"#)]
        #expect(try await f.failure("Tell me when it opens").contains("Watching"))
        #expect(f.mac.actions.isEmpty)
    }

    @Test func watchStopsOnAppSwitchAndAtBudget() async throws {
        let f = FlightFixture([#"{"text":"Loading","action":"wait"}"#, #"{"text":"Loading","action":"wait"}"#])
        #expect(try await f.failure("Tell me when it changes").contains("Text or Vision"))
        f.settings.sight = .text
        f.mac.beforeFrame = { [weak mac = f.mac] in mac?.pid += 1 }
        #expect(try await f.failure("Tell me when it changes").contains("app or display changed"))
        #expect(f.runner.calls == 1)
        f.settings.maxSteps = 1
        #expect(try await f.failure("Watch until it opens").contains("step limit"))
        #expect(f.runner.calls == 2 && f.mac.actions.isEmpty)
    }
}
