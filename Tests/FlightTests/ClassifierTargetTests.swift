import Foundation
import Testing

@testable import Flight

@MainActor struct ClassifierTargetTests {
    private let allow = #"{"verdict":"allow"}"#
    private let proposal = #"{"action":"type","text":"Synthetic line"}"#

    @Test(arguments: [false, true])
    func aLostFieldAtSessionConsentStopsBeforeSharingText(planned: Bool) async throws {
        let f = FlightFixture(planned ? [proposal, allow] : [allow])
        f.settings.classifier = true
        f.settings.classifierSharing = .remote("check.invalid")
        let grant = try await f.approval(planned ? "Write a greeting" : "Type: Synthetic line")
        try #require(grant.kind == .sharing && grant.button == "Allow session")
        f.mac.noField = true
        f.runner.approve(grant)
        #expect(try await f.failure().contains("field"))
        #expect(f.model.requests.map(\.review) == (planned ? [false] : []))
        #expect(f.runner.calls == (planned ? 1 : 0))
        #expect(f.mac.actions.isEmpty && f.runner.history.isEmpty)
    }

    @Test func aLostFindFieldAtBudgetReviewPreventsTheSecondCheck() async throws {
        let f = FlightFixture([allow, allow])
        f.settings.mode = .assist
        f.settings.maxCalls = 2
        f.settings.classifier = true
        f.settings.classifierSharing = .remote("check.invalid")
        let grant = try await f.approval("Find: blue and green")
        f.runner.approve(grant)
        let budget = try await f.approval()
        try #require(budget.kind == .budget && f.mac.actions == [.key("cmd+f")])
        f.mac.noField = true
        f.runner.approve(budget)
        #expect(try await f.failure().contains("field"))
        #expect(f.runner.calls == 1 && f.model.requests.count == 1)
        #expect(f.mac.actions == [.key("cmd+f")])
    }

    @Test func aLostFieldAtLiveConsentDoesNotSendTheTranscriptOrStep() async throws {
        let f = FlightFixture([allow])
        f.settings.sight = .vision
        f.settings.classifier = true
        f.settings.classifierSharing = .remote("check.invalid")
        f.runner.proposeLive(
            .type("Synthetic line"), heard: "Write a greeting",
            target: VoiceTarget(pid: 42, displayID: 7), jpeg: Data([1]), settings: f.settings
        ) { _, _, _ in }
        let grant = try await f.approval()
        try #require(grant.kind == .sharing && grant.button == "Share once")
        f.mac.noField = true
        f.runner.approve(grant)
        #expect(try await f.failure().contains("field"))
        #expect(f.runner.calls == 0 && f.model.requests.isEmpty)
        #expect(f.mac.actions.isEmpty)
    }

    @Test func aFieldLostDuringClassificationStillPreventsActionReview() async throws {
        let f = FlightFixture()
        f.settings.classifier = true
        f.settings.classifierSharing = .remote("check.invalid")
        f.model.suspended = { [mac = f.mac, allow] in
            mac.noField = true
            return Reply(allow)
        }
        let grant = try await f.approval("Type: Synthetic line")
        f.runner.approve(grant)
        #expect(try await f.failure().contains("field"))
        #expect(f.model.requests.count == 1 && f.mac.actions.isEmpty)
    }
}
