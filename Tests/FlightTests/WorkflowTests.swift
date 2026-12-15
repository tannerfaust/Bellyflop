import Testing

@testable import Flight

@MainActor @Suite struct WorkflowTests {
    @Test func offlineMathIsNarrowAndPrecise() {
        for (input, answer) in [
            ("What is 17 times 19?", "323"), ("0.1 + 0.2", "0.3"), ("5 ÷ 2", "2.5"),
            ("25% of 60", "15"), ("-7 minus 3", "-10"), ("6/0", "Division by zero is undefined."),
        ] {
            #expect(Command.parse(input) == .act(.answer(answer)))
        }
        #expect(Command.parse("type 1+2") == .act(.type("1+2")))
        #expect(Command.parse("1+2 and run this") == .model)
        #expect(Command.parse("4 * (7+2)") == .model)
    }
    @Test func consentPrecedesScreenRead() async throws {
        let fixture = FlightFixture([#"{"action":"answer","text":"Ready"}"#])
        fixture.settings.sight = .vision
        fixture.settings.destination = "example.invalid"
        _ = try await fixture.approval("Where am I?")
        #expect(fixture.mac.captures.isEmpty)
        fixture.mac.labels = "[50,90] Current"
        fixture.runner.approve()
        _ = try await fixture.next()
        #expect(fixture.model.requests.first?.prompt.contains("Current") == true)
    }
    @Test func fallbackForVisualDescriptionsIsGuideOnly() async throws {
        let f = FlightFixture([#"{"action":"click","x":20,"y":50}"#])
        f.settings.sight = .vision
        f.settings.mode = .assist
        #expect(try await f.failure("Point to the red button").contains("Guide"))
        #expect(f.mac.actions.isEmpty)
        #expect(f.mac.captures.count == 2)
    }
    @Test func sequenceNeedsEvidence() {
        var plan = Instructions("Select Coral, then click Apply")
        #expect(plan.current.hasPrefix("Select Coral"))
        plan.didPerform(.click(Point(50, 50), count: 1, right: false), near: "Mint")
        #expect(plan.remaining.count == 2)
        plan.didPerform(.click(Point(50, 50), count: 1, right: false), near: "Coral")
        #expect(plan.current == "click Apply")
        #expect(Instructions("Type one, then click Save").remaining.count == 1)
        #expect(Instructions("If possible, open Notes, then click New").remaining.count == 1)
    }
    @Test func prematureSuccessIsRejected() async throws {
        let f = FlightFixture([#"{"action":"answer","text":"Done"}"#])
        #expect(try await f.failure("Select Coral, then click Apply").contains("stopped"))
    }
}
