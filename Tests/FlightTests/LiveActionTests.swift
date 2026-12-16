import Foundation
import Testing

@testable import Flight

@MainActor @Suite struct LiveActionTests {
    private func attempt(
        _ fixture: FlightFixture, _ action: Action, heard: String = "please do this",
        pid: Int32 = 42, display: UInt32 = 7, data: Data = Data([4]), fail: Bool = false
    ) {
        fixture.runner.proposeLive(
            action, heard: heard, target: VoiceTarget(pid: pid, displayID: display), jpeg: data,
            settings: fixture.settings
        ) { candidate, sent, frame in
            #expect(candidate == action)
            #expect(sent == data)
            #expect(frame.jpeg == Data([1, 2, 3]))
            if fail { throw FlightError.message("Reference changed") }
        }
    }

    @Test func fullAccessRunsOnlyValidatedLiveSteps() async throws {
        let f = FlightFixture()
        f.settings.mode = .fullAccess
        f.settings.sight = .vision
        let action = Action.click(Point(400, 200), count: 1, right: false)
        attempt(f, action, fail: true)
        #expect(try await f.failure().contains("Reference changed"))
        #expect(f.mac.actions.isEmpty)
        attempt(f, action)
        #expect(try await f.next() == .done(action.summary))
        #expect(f.mac.actions == [action])
    }

    @Test func evenAssistNeedsExplicitApprovalForEveryControl() async throws {
        let actions: [Action] = [
            .open("Notes"), .key("cmd+f"), .click(Point(400, 200), count: 1, right: false),
            .type("hello"), .scroll(100, at: nil), .move(Point(240, 420)), .drag(Point(50, 50), Point(90, 90)),
        ]
        for action in actions {
            let f = FlightFixture()
            f.settings.mode = .assist
            f.settings.sight = .vision
            attempt(f, action)
            let approval = try await f.approval()
            #expect(approval.kind == .action)
            #expect(f.mac.actions.isEmpty)
            #expect(f.mac.captures == [.init(image: true, ocr: true)])
            f.runner.approve(approval)
            let state = try await f.next()
            guard case .done = state else {
                Issue.record("Approved proposal did not finish")
                continue
            }
            #expect(f.mac.actions == [action])
            #expect(f.model.requests.isEmpty)
            #expect(f.runner.lastGoal.isEmpty)
            #expect(!f.runner.canResume)
        }
    }

    @Test func classifierConsentCannotAuthorizeAnotherReviewOrOrdinaryPlanner() async throws {
        let f = FlightFixture([#"{"verdict":"allow"}"#, #"{"verdict":"allow"}"#])
        f.settings.sight = .vision
        f.settings.classifier = true
        f.settings.destination = "review.example"
        for _ in 0..<2 {
            attempt(f, .key("left"))
            let share = try await f.approval()
            #expect(share.kind == .sharing)
            #expect(share.button == "Share once")
            f.runner.approve(share)
            let control = try await f.approval()
            #expect(control.kind == .action)
            f.runner.approve(control)
            _ = try await f.next()
        }
        #expect(f.runner.history.isEmpty)
        #expect(f.mac.actions.count == 2)
        let planner = try await f.approval("What is highlighted?")
        #expect(planner.kind == .sharing)
        #expect(planner.button == "Allow session")
        f.runner.stop()
    }

    @Test func evidenceOrScopeChangeAborts() async throws {
        for n in 0..<8 {
            let f = FlightFixture()
            f.settings.sight = n == 0 ? .off : .vision
            f.mac.secure = n == 1
            f.settings.mode = n == 2 ? .guide : .review
            attempt(
                f, .key("return"), heard: n == 3 ? "" : "press return", pid: n == 4 ? 10 : 42,
                display: n == 5 ? 8 : 7, data: n == 6 ? Data() : Data([1]), fail: n == 7)
            _ = try await f.failure()
            #expect(f.mac.actions.isEmpty)
            #expect(f.model.requests.isEmpty)
        }
    }

    @Test func liveClassifierReceivesTheEntireBoundedGoal() async throws {
        let f = FlightFixture([#"{"verdict":"block"}"#])
        f.settings.sight = .vision
        f.settings.classifier = true
        let goal = String(repeating: "x", count: 2001) + " Leave this field unchanged."
        attempt(f, .key("return"), heard: goal)
        _ = try await f.failure()
        #expect(f.model.requests.first?.prompt.contains(goal) == true)
        #expect(f.mac.actions.isEmpty && f.runner.history.isEmpty)
    }

    @Test func oversizeLiveProposalStopsBeforeSamplingOrReview() async throws {
        let f = FlightFixture([#"{"verdict":"block"}"#])
        f.settings.sight = .vision
        f.settings.classifier = true
        attempt(f, .key("return"), heard: String(repeating: "я", count: 4001))
        _ = try await f.failure()
        #expect(f.mac.captures.isEmpty && f.model.requests.isEmpty && f.mac.actions.isEmpty)
    }

    @Test func classifierCanOnlyRestrict() async throws {
        for reply in ["allow", "review", "block", "broken"] {
            let f = FlightFixture([#"{"verdict":"\#(reply)"}"#])
            f.settings.sight = .vision
            f.settings.classifier = true
            attempt(f, .type("Hi"))
            if reply == "allow" || reply == "review" {
                let approval = try await f.approval()
                #expect(approval.kind == .action)
                f.runner.pause(forSpeech: true)
                f.runner.approve(approval)
                #expect(!f.runner.canResume)
                #expect(f.runner.phase == .paused)
            } else {
                _ = try await f.failure()
            }
            #expect(f.model.requests.count == 1)
            #expect(f.model.requests[0].jpeg == nil)
            #expect(f.mac.actions.isEmpty)
        }
    }

    @Test func stoppedAndReplacedApprovalsAreInert() async throws {
        let f = FlightFixture()
        f.settings.sight = .vision
        attempt(f, .type("one"))
        let old = try await f.approval()
        attempt(f, .type("two"))
        let new = try await f.approval()
        f.runner.approve(old)
        #expect(f.runner.phase == .approval(new))
        f.runner.stop()
        f.runner.approve(new)
        #expect(f.runner.phase == .idle)
        #expect(f.mac.actions.isEmpty)
    }

    @Test func annotationsWorkInGuideWithoutRunningTheirLabel() async throws {
        let f = FlightFixture()
        f.settings.mode = .guide
        f.settings.sight = .vision
        let note = Action.mark(Mark(.note, at: Point(500, 250), text: "open Notes"))
        attempt(f, note)
        _ = try await f.next()
        #expect(f.mac.actions == [note])
        #expect(f.yielded == 0)
    }

    @Test(arguments: [false, true])
    func liveUsesTheExplicitClassifierEvenWithOrdinarySettings(remotePlanner: Bool) async throws {
        let f = FlightFixture([#"{"verdict":"allow"}"#])
        defer { f.runner.stop() }
        f.settings.sight = .vision
        f.settings.classifier = true
        f.settings.classifierSharing = .remote("check.example.invalid")
        f.settings.destination = remotePlanner ? "plan.example.invalid" : nil
        attempt(f, .key("left"))
        let grant = try await f.approval()
        #expect(grant.kind == .sharing && grant.button == "Share once")
        #expect(grant.title.contains("check.example.invalid") && !grant.title.contains("plan.example.invalid"))
        #expect(f.model.requests.isEmpty && f.mac.actions.isEmpty)
    }

    @Test func liveLocalCheckDoesNotAskToShareWithThePlanner() async throws {
        let f = FlightFixture([#"{"verdict":"allow"}"#])
        defer { f.runner.stop() }
        f.settings.sight = .vision
        f.settings.classifier = true
        f.settings.classifierSharing = .local
        f.settings.destination = "plan.example.invalid"
        attempt(f, .key("left"))
        let grant = try await f.approval()
        #expect(grant.kind == .action && f.mac.actions.isEmpty)
        #expect(f.model.requests.map(\.review) == [true])
    }
}
