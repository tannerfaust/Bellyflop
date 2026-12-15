import Testing

@testable import Flight

@MainActor
struct CaptionTests {
    @Test(arguments: [
        ("Where is the Reading mode button.", "Reading mode"),
        ("Where is the Reading List button?", "Reading List"),
        ("Where is the Reading view tab?", "Reading view"),
        ("Point at the button reading Reading List", "Reading List"),
        ("Where is the Quiet Reading view tab?", "Quiet Reading view"),
        ("Which button says Reading mode?", "Reading mode"),
    ])
    func captionNeedsALabelCue(_ input: String, _ label: String) {
        #expect(Command.suggestion(for: input) == "Point to " + label)
    }

    @Test func readingCanBeginAnEntireTitle() async throws {
        let f = FlightFixture()
        f.settings.sight = .text
        f.mac.labels = "[128,143] mode\n[751,366] Reading mode"
        let proposal = try #require(Command.suggestion(for: "Where is the Reading mode button?"))
        #expect(Command.parse(proposal) == .locate("Reading mode", .pointer))

        _ = try await f.next(proposal)

        #expect(f.mac.actions == [.mark(Mark(.pointer, at: Point(751, 366), text: "Reading mode"))])
        #expect(f.model.requests.isEmpty)
    }
}
