import Testing

@testable import Flight

@MainActor struct LabelReviewTests {
    @Test(arguments: [
        "Click the “Save As” button", "Click Save As", "Point to “Save As”",
    ])
    func overlappingLabelsStopBeforeReviewOrClassification(_ request: String) async throws {
        let save = "[500,500] Save As"
        let other = "[500,500] Delete"
        for labels in [save + "\n" + other, other + "\n" + save] {
            let f = FlightFixture()
            defer { f.runner.stop() }
            f.settings.sight = .text
            f.settings.mode = .assist
            f.settings.classifier = true
            f.settings.destination = "synthetic.invalid"
            f.mac.labels = labels
            guard case .failed(let reason) = try await f.next(request) else {
                Issue.record("A shared target reached review or drew a mark")
                continue
            }
            #expect(reason.contains("overlap"))
            #expect(f.mac.actions.isEmpty && f.model.requests.isEmpty && f.reported.isEmpty)
            #expect(f.mac.captures.count == 1 && f.yielded == 0)
        }
    }

    @Test func exactReviewKeepsTheDistinguishingSuffix() async throws {
        let f = FlightFixture()
        defer { f.runner.stop() }
        f.settings.sight = .text
        f.settings.mode = .assist
        let prefix = String(repeating: "Project ", count: 11)
        let title = prefix + "A"
        f.mac.labels = "[499,500] \(prefix)B\n[500,500] \(title)"
        let approval = try await f.approval("Click the “\(title)” link")
        #expect(approval.point == Point(500, 500))
        #expect(approval.detail.contains("“\(title)”"))
        #expect(f.mac.actions.isEmpty)
        f.runner.approve(approval)
        #expect(try await f.next() == .done("Clicked “\(title)”."))
        #expect(f.mac.actions == [.click(Point(500, 500), count: 1, right: false)])
    }
}
