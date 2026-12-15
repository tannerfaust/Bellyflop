import Foundation
import Testing

@testable import Flight

@MainActor
@Suite("Watch scope and evidence", .timeLimit(.minutes(1)))
struct WatchTests {
    @Test(arguments: [true, false])
    func localWatchStopsBeforeMarkingAnotherAppOrDisplay(changeApp: Bool) async throws {
        let f = FlightFixture()
        f.settings.sight = .vision
        f.settings.destination = "example.invalid"
        f.mac.beforeFrame = { [weak mac = f.mac] in
            guard let mac, mac.captures.count == 2 else { return }
            if changeApp { mac.pid += 1 } else { mac.displayID += 1 }
            mac.labels = "[900,250] Ready"
        }
        let result = try await f.next("Watch for Ready")
        #expect(f.mac.actions.isEmpty && f.model.requests.isEmpty)
        #expect(f.mac.captures.count == 2 && f.mac.captures.allSatisfy { !$0.image })
        guard case .failed(let reason) = result else {
            Issue.record("Watch used a different app or display: \(result)")
            return
        }
        #expect(reason.contains("app or display changed"))
    }

    @Test func localWatchWaitsForTheWholeLabel() async throws {
        let f = FlightFixture()
        f.settings.sight = .text
        f.mac.beforeFrame = { [weak mac = f.mac] in
            mac?.labels = mac?.captures.count == 1 ? "[20,50] Not ready" : "[650,250] READY"
        }
        #expect(try await f.next("Watch for Ready") == .done("Found “READY”."))
        #expect(f.mac.captures.count == 2 && f.mac.actions.count == 1)
        #expect(f.model.requests.isEmpty)
    }

    private let waiting = #"{"action":"wait","text":"Still loading"}"#
    private let finished = #"{"action":"answer","text":"Finished"}"#

    @Test(arguments: [Sight.text, .vision])
    func sameEvidenceCostsOnePredictionUntilItChanges(sight: Sight) async throws {
        let f = FlightFixture([waiting, finished])
        f.settings.sight = sight
        f.settings.maxSteps = 3
        f.mac.labels = "[1,1] Loading"
        f.mac.beforeFrame = { [weak mac = f.mac] in
            guard let mac, mac.captures.count == 3 else { return }
            if sight == .vision { mac.imageData = Data([4, 5, 6]) } else { mac.labels = "[1,1] Done" }
        }
        #expect(try await f.next("Tell me when it finishes") == .done("Finished"))
        #expect(f.mac.captures.count == 3 && f.runner.calls == 2)
        let last = try #require(f.model.requests.last)
        if sight == .vision {
            #expect(last.jpeg == Data([4, 5, 6]))
        } else {
            #expect(last.prompt.contains("Done"))
        }
        #expect(f.mac.actions.isEmpty)
    }

    @Test func returningToAnOlderScreenNeedsAnotherPrediction() async throws {
        let f = FlightFixture([waiting, waiting, finished])
        f.settings.sight = .text
        f.settings.maxSteps = 4
        f.mac.beforeFrame = { [weak mac = f.mac] in
            guard let mac else { return }
            mac.labels = mac.captures.count == 3 ? "[1,1] B" : "[1,1] A"
        }
        #expect(try await f.next("Watch until it opens") == .done("Finished"))
        #expect(f.mac.captures.count == 4 && f.runner.calls == 3)
        #expect(f.model.requests.first?.prompt == f.model.requests.last?.prompt)
        #expect(f.mac.actions.isEmpty)
    }

    @Test func newWatchReusesSessionConsentButChecksEvidenceAgain() async throws {
        let f = FlightFixture([waiting, finished])
        f.settings.sight = .vision
        f.settings.destination = "example.invalid"
        f.settings.maxSteps = 1
        let request = try await f.approval("Watch until it opens")
        #expect(request.kind == .sharing && f.mac.captures.isEmpty)
        f.runner.approve(request)
        #expect(try await f.failure().contains("step limit"))
        #expect(try await f.next("Watch until it opens") == .done("Finished"))
        #expect(f.mac.captures.count == 2 && f.runner.calls == 2)
    }

    @Test func unchangedFramesStillExhaustTheObservationLimit() async throws {
        let f = FlightFixture([waiting, waiting])
        f.settings.sight = .text
        f.settings.maxSteps = 2
        #expect(try await f.failure("Watch until the window opens").contains("step limit"))
        #expect(f.mac.captures.count == 2 && f.runner.calls == 1)
        #expect(f.mac.actions.isEmpty)
    }
}
