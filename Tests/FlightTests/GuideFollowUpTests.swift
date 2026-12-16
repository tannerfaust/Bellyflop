import Testing

@testable import Flight

@MainActor struct GuideFollowUpTests {
    private func pointed() async throws -> FlightFixture {
        let f = FlightFixture()
        f.settings.sight = .text
        f.mac.labels = "[450,100] Export"
        #expect(try await f.next("Point to Export") == .done("Found “Export”."))
        return f
    }

    @Test(arguments: ["Click it", "Now click that", "Can you click it?", "Click that button."])
    func followUpReadsTheLabelAgainAndReviewsItsNewLocation(_ request: String) async throws {
        let f = try await pointed()
        f.settings.mode = .assist
        f.mac.labels = "[450,100] Delete\n[600,220] Export\n[702,200] It"
        let card = try await f.approval(request)
        #expect(card.point == Point(600, 220) && card.detail.contains("Export"))
        #expect(f.mac.actions.count == 1 && f.mac.captures.count == 2)
        f.runner.approve(card)
        #expect(try await f.next() == .done("Clicked “Export”."))
        #expect(f.mac.actions.last == .click(Point(600, 220), count: 1, right: false))
        #expect(f.runner.calls == 0)
    }

    @Test(arguments: ["app", "display", "gone", "ambiguous", "stop", "reset", "guide", "changed"])
    func staleOrUnclearFollowUpsNeverClick(_ change: String) async throws {
        let f = try await pointed()
        switch change {
        case "app": f.mac.pid += 1
        case "display": f.mac.displayID += 1
        case "gone": f.mac.labels = "[450,100] Delete"
        case "ambiguous": f.mac.labels += "\n[600,220] Export"
        case "stop": f.runner.stop()
        case "reset": f.runner.reset()
        case "guide": f.settings.mode = .guide
        default: f.mac.labels = "[450,100] Export all"
        }
        if change == "stop" || change == "reset" { #expect(try await f.next() == .idle) }
        _ = try await f.failure("Click it")
        #expect(f.mac.actions.count == 1 && f.runner.calls == 0)
    }

    @Test func explicitQuotedItIsStillLiteral() async throws {
        let f = try await pointed()
        f.mac.labels += "\n[675,400] It"
        let card = try await f.approval("Click “It”")
        #expect(card.point == Point(675, 400))
        f.runner.stop()
    }
}
