import Testing

@testable import Flight

@MainActor struct QuotedLabelTests {
    @Test(arguments: [
        "Where is the “Reading List” button?", "Show me where the “Reading List” tab is.",
        "Point to the \"Reading List\" menu item", "Point at the button labeled “Reading List”",
        "Could you point to “Reading List”?", "Please show me the “Reading List” control.",
        "Where is the ‘Reading List’ button?", "Point to 「Reading List」",
    ])
    func requestsForAnExactLabelStayOnDevice(_ request: String) async throws {
        let f = FlightFixture()
        f.settings.sight = .text
        f.settings.mode = .guide
        f.settings.destination = "synthetic.invalid"
        f.mac.labels = "[24,52] Reading List options\n[51,83] Reading List\n[771,12] List"
        #expect(try await f.next(request) == .done("Found “Reading List”."))
        #expect(f.mac.actions == [.mark(Mark(.pointer, at: Point(51, 83), text: "Reading List"))])
        #expect(f.model.requests.isEmpty)
    }

    @Test(arguments: [
        "Click the “Save  As” button", "Could you click the “Save  As” menu item?",
        "Please click the button labeled \"Save  As\".", "Click \"Save  As\"",
    ])
    func clickStillRequiresApproval(_ request: String) async throws {
        let f = FlightFixture()
        f.settings.sight = .text
        f.settings.mode = .assist
        f.mac.labels = "[44,34] Save\n[251,777] Save  As\n[824,500] Save  As copy"
        let review = try await f.approval(request)
        #expect(review.point == Point(251, 777) && review.detail.contains("Save  As"))
        #expect(f.mac.actions.isEmpty && f.model.requests.isEmpty)
        f.runner.approve(review)
        #expect(try await f.next() == .done("Clicked “Save  As”."))
        #expect(f.mac.actions == [.click(Point(251, 777), count: 1, right: false)])
    }

    @Test(arguments: ["Point to “Save”", "Click the “Save” button", "Where is “Save”?"])
    func noGuessOnMissingOrAmbiguousQuotedTitle(_ request: String) async throws {
        for labels in ["[32,42] Save As\n[11,22] Save!", "[11,22] Save\n[33,44] Save"] {
            let f = FlightFixture()
            f.settings.sight = .text
            f.settings.destination = "synthetic.invalid"
            f.mac.labels = labels
            defer { f.runner.stop() }
            guard case .failed = try await f.next(request) else {
                Issue.record("Expected to stop on a missing or ambiguous quoted title")
                continue
            }
            #expect(f.mac.actions.isEmpty && f.model.requests.isEmpty)
        }
    }

    @Test func quotedCommandsAreOnlyLabels() async throws {
        let f = FlightFixture()
        f.settings.sight = .text
        f.mac.labels = "[423,712] Stop then Open Safari"
        #expect(
            try await f.next("Where is the “Stop then Open Safari” tab?")
                == .done("Found “Stop then Open Safari”."))
        #expect(f.mac.actions == [.mark(Mark(.pointer, at: Point(423, 712), text: "Stop then Open Safari"))])
        #expect(f.model.requests.isEmpty)
    }
}
