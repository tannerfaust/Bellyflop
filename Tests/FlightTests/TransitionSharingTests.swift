import Foundation
import Testing

@testable import Flight

@MainActor struct TransitionSharingTests {
    private let open = #"{"action":"open","text":"Notes"}"#
    private let done = #"{"action":"answer","text":"Ready"}"#
    private let host = "planner.invalid"

    private func begin(_ f: FlightFixture) async throws {
        f.settings.destination = host
        let share = try await f.approval("Check this report and show the next section")
        try #require(share.kind == .sharing && f.mac.captures.isEmpty)
        f.runner.approve(share)
    }

    @Test(arguments: [
        #"{"action":"open","text":"Notes"}"#,
        #"{"action":"click","x":20,"y":30}"#,
        #"{"action":"drag","x":20,"y":30,"x2":60,"y2":70}"#,
        #"{"action":"key","text":"cmd+tab"}"#,
    ])
    func changedPIDNeedsSharingEvenWithTheSameAppName(_ action: String) async throws {
        let f = FlightFixture([action, done])
        f.settings.sight = .vision
        f.mac.beforeFrame = { [weak mac = f.mac] in
            guard let mac, mac.captures.count == 2 else { return }
            mac.pid += 1
            mac.imageData = Data([9])
            mac.labels = "[2,4] Before consent"
        }
        try await begin(f)
        let step = try await f.approval()
        try #require(step.kind == .action && f.mac.actions.isEmpty)
        f.runner.approve(step)
        let share = try await f.approval()
        #expect(share.kind == .sharing && share.title.contains(host))
        #expect(share.detail.contains("Editor") && !share.detail.contains("Before consent"))
        #expect(f.mac.actions.count == 1 && f.runner.calls == 1)
        f.mac.imageData = Data([7])
        f.mac.labels = "[2,4] After consent"
        f.runner.approve(share)
        #expect(try await f.next() == .done("Ready"))
        try #require(f.model.requests.count == 2)
        let last = f.model.requests[1]
        #expect(last.jpeg == Data([7]) && last.prompt.contains("After consent"))
        #expect(!last.prompt.contains("Before consent"))
    }

    @Test(arguments: [true, false])
    func changedDisplayCannotRedirectASecondTime(stop: Bool) async throws {
        let f = FlightFixture([open, done])
        f.settings.mode = .assist
        f.settings.sight = .text
        f.mac.beforeFrame = { [weak mac = f.mac] in
            if mac?.captures.count == 2 { mac?.displayID = 8 }
        }
        try await begin(f)
        let launch = try await f.approval()
        try #require(launch.kind == .action && f.mac.actions.isEmpty)
        f.runner.approve(launch)
        let share = try await f.approval()
        try #require(share.kind == .sharing)
        if stop {
            f.runner.stop()
            f.runner.approve(share)
            #expect(try await f.next() == .idle)
        } else {
            f.mac.pid += 1
            f.runner.approve(share)
            #expect(try await f.failure().contains("app or display changed"))
        }
        #expect(f.runner.calls == 1 && f.model.requests.count == 1)
    }

    @Test func budgetAndClassifierApprovalDoNotGrantAnotherApp() async throws {
        let f = FlightFixture([open, #"{"verdict":"allow"}"#, done])
        f.settings.classifier = true
        f.settings.classifierSharing = .remote(host)
        f.settings.maxCalls = 4
        f.settings.sight = .off
        try await begin(f)
        let check = try await f.approval()
        try #require(check.kind == .sharing)
        f.runner.approve(check)
        let step = try await f.approval()
        try #require(step.kind == .action)
        f.runner.approve(step)
        let budget = try await f.approval()
        try #require(budget.kind == .budget)
        f.mac.pid += 1
        f.runner.approve(budget)
        let share = try await f.approval()
        try #require(share.kind == .sharing && share.detail.contains("app name"))
        #expect(f.model.requests.map(\.review) == [false, true])
        f.runner.approve(share)
        #expect(try await f.next() == .done("Ready"))
        #expect(f.model.requests.allSatisfy { $0.jpeg == nil })
    }

    @Test(arguments: [true, false])
    func localNavigationAndUnchangedRemoteScopeNeedNoExtraPrompt(local: Bool) async throws {
        let f = FlightFixture([open, done])
        f.settings.sight = .vision
        if local {
            f.mac.beforeFrame = { [weak mac = f.mac] in
                if mac?.captures.count == 2 { mac?.pid += 1 }
            }
            f.runner.submit("Check this report", settings: f.settings)
        } else {
            try await begin(f)
        }
        let step = try await f.approval()
        try #require(step.kind == .action)
        f.runner.approve(step)
        #expect(try await f.next() == .done("Ready"))
        #expect(f.runner.calls == 2 && f.mac.captures.count == 2)
    }
}
