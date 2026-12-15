import Testing

@testable import Flight

@MainActor struct LaunchSequenceConsentTests {
    private let safari = #"{"action":"open","text":"Safari"}"#
    private let tab = #"{"action":"key","text":"tab"}"#
    private let select = #"{"action":"key","text":"cmd+a"}"#
    private let done = #"{"action":"answer","text":"Done"}"#

    @Test(arguments: [
        "Open Safari then launch Notes, actually cancel both",
        "Open Safari then press Tab only if I say start",
        "Open Safari then click OK. Never mind, do nothing.",
    ])
    func aLaterUnresolvedClauseRequiresReviewBeforeTheFirstLaunch(_ goal: String) async throws {
        let f = FlightFixture([safari, done])
        defer { f.runner.stop() }
        f.settings.mode = .assist
        let card = try await f.approval(goal)
        #expect(card.kind == .action && card.detail == "Open Safari")
        #expect(f.mac.actions.isEmpty && f.yielded == 0)
        #expect(f.model.requests.count == 1)
        #expect(f.model.requests.first?.prompt.contains(goal) == false)
    }

    @Test(arguments: ["Open Safari then launch Notes", "Do not launch Notes"])
    func unrelatedShortcutCannotReplaceALaunch(_ goal: String) async throws {
        let f = FlightFixture([select, done])
        defer { f.runner.stop() }
        f.settings.mode = .assist
        let card = try await f.approval(goal)
        #expect(card.kind == .action && card.detail == "Press cmd+a")
        #expect(f.mac.actions.isEmpty && f.yielded == 0)
    }

    @Test func knownShortcutAndLaunchStillRunInOrder() async throws {
        let f = FlightFixture([tab, safari, done])
        f.settings.mode = .assist
        #expect(try await f.next("Press Tab then launch Safari") == .done("Done"))
        #expect(f.mac.actions == [.key("tab"), .open("Safari")])
    }
}
