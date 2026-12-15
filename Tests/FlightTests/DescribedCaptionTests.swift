import Testing

@testable import Flight

@MainActor
struct DescribedCaptionTests {
    @Test(arguments: ["the button that says", "the tab marked", "the field reading", "a link named"])
    func cueWordsStayOutOfTheLookup(_ head: String) async throws {
        let f = scene()
        f.mac.labels = "[119,109] \(head) “Keep both”\n[401,420] Keep both"
        _ = try await f.next("Point to \(head) “Keep both”")
        #expect(f.mac.actions == [.mark(Mark(.pointer, at: Point(401, 420), text: "Keep both"))])
        #expect(f.model.requests.isEmpty)
    }

    @Test(arguments: ["the button beside “Keep both”", "the words beneath “Keep both”", "“One” or “Two”"])
    func unresolvedDescriptionsCannotSelectTheirOwnText(_ description: String) async throws {
        for verb in ["Point to", "Click"] {
            let f = scene()
            defer { f.runner.stop() }
            f.mac.labels = "[119,109] \(description)\n[401,420] Keep both"
            guard case .failed = try await f.next(verb + " " + description) else {
                Issue.record("An ambiguous request reached review or a drawing")
                continue
            }
            #expect(f.mac.actions.isEmpty && f.model.requests.isEmpty && f.mac.captures.isEmpty)
        }
    }

    private func scene() -> FlightFixture {
        let f = FlightFixture()
        f.settings.sight = .text
        f.mac.labels = "[119,109] the button that says “Keep both”\n[401,420] Keep both"
        return f
    }

    @Test func aDescriptionMustNotOutrankItsCaption() async throws {
        let f = scene()

        _ = try await f.next("Point to the button that says “Keep both”")

        #expect(f.mac.actions == [.mark(Mark(.pointer, at: Point(401, 420), text: "Keep both"))])
        #expect(f.model.requests.isEmpty)
    }

    @Test func reviewTheNamedButtonBeforeClicking() async throws {
        let f = scene()
        defer { f.runner.stop() }

        let review = try await f.approval("Click the button that says “Keep both”")

        #expect(f.mac.actions.isEmpty)
        try #require(review.point == Point(401, 420))
        f.runner.approve(review)
        _ = try await f.next()
        #expect(f.mac.actions == [.click(Point(401, 420), count: 1, right: false)])
    }

    @Test func explicitlyQuotedDescriptionCanStillBeSelected() async throws {
        let f = scene()
        defer { f.runner.stop() }

        let review = try await f.approval("Click «the button that says “Keep both”»")

        #expect(review.point == Point(119, 109))
        #expect(f.mac.actions.isEmpty)
    }
}
