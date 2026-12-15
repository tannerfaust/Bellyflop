import Testing

@testable import Flight

@MainActor
struct PointPhraseTests {
    @Test(arguments: [
        ("Please show me where the Save button is.", "Save"),
        ("Show me where the Cedar mode tab is", "Cedar mode tab"),
        ("Show me where the Cedar mode tab is", "The Cedar mode"),
        ("Show me where the Reading List button is?", "Reading List"),
    ])
    func fullVisibleCaptionWinsOverADescription(_ input: String, _ caption: String) async throws {
        let f = FlightFixture()
        f.settings.sight = .text
        f.mac.labels = "[240,144] mode\n[123,336] \(caption)"
        _ = try await f.next(input)
        #expect(f.mac.actions == [.mark(Mark(.pointer, at: Point(123, 336), text: caption))])
        #expect(f.mac.captures.count == 1 && f.model.requests.isEmpty)
    }

    @Test func competingWholeCaptionsNeedClarification() async throws {
        let f = FlightFixture()
        f.settings.sight = .text
        f.mac.labels = "[51,20] Cedar mode\n[861,45] Cedar mode tab"
        #expect(try await f.failure("Show me where the Cedar mode tab is").contains("Several"))
        #expect(f.model.requests.isEmpty && f.mac.actions.isEmpty)
    }

    @Test func clickDoesNotUseThePointerFallback() async throws {
        let f = FlightFixture()
        f.settings.sight = .text
        f.mac.labels = "[51,20] Cedar mode"
        #expect(try await f.failure("Click the Cedar mode tab").contains("find"))
        #expect(f.model.requests.isEmpty && f.mac.actions.isEmpty)
    }

    @Test func showMeWhereUsesAUniqueVisibleTab() async throws {
        let f = FlightFixture()
        f.settings.sight = .text
        f.mac.labels = "[128,143] mode\n[751,366] Cedar mode"

        _ = try await f.next("Show me where the Cedar mode tab is")

        #expect(f.mac.actions == [.mark(Mark(.pointer, at: Point(751, 366), text: "Cedar mode"))])
        #expect(f.mac.captures.count == 1)
        #expect(f.model.requests.isEmpty)
    }

    @Test func explicitTitleIsNotShortenedToAnotherLabel() async throws {
        let f = FlightFixture()
        f.settings.sight = .text
        f.mac.labels = "[128,143] Cedar mode\n[751,366] The Cedar mode tab"

        _ = try await f.next("Point to The Cedar mode tab")

        #expect(f.mac.actions == [.mark(Mark(.pointer, at: Point(751, 366), text: "The Cedar mode tab"))])
        #expect(f.model.requests.isEmpty)
    }
}
