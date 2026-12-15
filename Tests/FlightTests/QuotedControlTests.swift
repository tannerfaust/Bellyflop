import Testing

@testable import Flight

@MainActor
struct QuotedControlTests {
    @Test(arguments: [
        "\"Scroll down\"", "“Scroll up”", "“Read screen”", "\"Clear drawings\"",
        "“Open Find”", "“Show pointer”", "Please \"Clear\".", "“Open Mail”",
    ])
    func quotedExamplesCannotReadOrControlTheComputer(_ input: String) async throws {
        for remote in [false, true] {
            let f = FlightFixture()
            f.settings.destination = remote ? "synthetic.invalid" : nil
            f.settings.sight = .text
            f.settings.mode = .assist
            defer { f.runner.stop() }
            #expect(try await f.failure(input).contains("quotation marks"))
            #expect(f.mac.actions.isEmpty && f.mac.pins == 0)
            #expect(f.mac.captures.isEmpty && f.model.requests.isEmpty)
        }
    }

    @Test func payloadsKeepTheirOriginalMeaning() {
        #expect(Command.parse("Type: “Read screen”") == .act(.type("“Read screen”")))
        #expect(Command.parse("Point to “Save”") == .locate("“Save”", .pointer))
        #expect(Command.parse("“Stop”") == .stop)
    }

    @Test(arguments: [
        "Research and development", "Stop then Open Safari", "Q4  Plan…", "“Look here”",
        "Stop!", "Type:Hello", "2 plus 2", "Do not click Save",
    ])
    func findLiteralRequiresBothApprovals(_ query: String) async throws {
        let f = FlightFixture()
        let show = try await f.approval("Find: " + query)
        #expect(show.detail == "Press cmd+f" && f.mac.actions.isEmpty)
        f.runner.approve(show)
        let text = try await f.approval()
        #expect(text.detail == "Type “\(query)”")
        #expect(f.mac.actions == [.key("cmd+f")])
        f.runner.approve(text)
        guard case .done = try await f.next() else {
            Issue.record("Find did not finish")
            return
        }
        #expect(f.mac.actions == [.key("cmd+f"), .type(query)])
        #expect(f.model.requests.isEmpty)
        #expect(!f.runner.history.joined().contains(query))
    }
}
