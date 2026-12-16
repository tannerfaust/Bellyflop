import Testing

@testable import Flight

@MainActor struct FormTests {
    let goal = "Fill in the form with name Jordan and city London"

    @Test func onlyExplicitAssignmentsCanType() {
        #expect(
            Command.parse("Fill form: First name=Jill Lee, City=New York")
                == .fill([
                    FormEntry(label: "First name", value: "Jill Lee"),
                    FormEntry(label: "City", value: "New York"),
                ]))
        for request in [
            "Fill in the form with name Jordan if ready", "Fill the form with name Jordan and then submit",
            "Fill form: Name=A, name=B", "Fill form: Name=A, City=", "Fill form: Name=A\nCity=London",
            "Fill form: Name=A, Submit", "Fill form: Name=A, 2=B",
        ] {
            guard case .act(.answer) = Command.parse(request) else {
                Issue.record("Expected help for \(request)")
                continue
            }
        }
        #expect(Command.parse("Type " + goal) == .act(.type(goal)))
        #expect(Command.parse("Don't " + goal) == .model)
    }

    @Test func fullAccessChecksEachStepAndKeepsValuesOutOfHistory() async throws {
        let f = FlightFixture(Array(repeating: #"{"verdict":"allow"}"#, count: 3))
        f.settings.mode = .fullAccess
        f.settings.classifier = true
        f.settings.sight = .vision
        let mac = f.mac
        mac.formCheck = { [unowned mac] label, count in
            let index = mac.actions.count
            #expect(label == (index < 2 ? "name" : "city"))
            #expect(count == (index.isMultiple(of: 2) ? 0 : 6))
        }
        #expect(try await f.next(goal) == .done("Entered text in 2 fields."))
        #expect(mac.actions == [.type("Jordan"), .key("tab"), .type("London")])
        #expect(mac.pins == 1 && mac.captures.allSatisfy { !$0.ocr && !$0.image })
        #expect(f.model.requests.count == 3 && f.model.requests.allSatisfy { $0.review && $0.jpeg == nil })
        #expect(!f.runner.history.contains { $0.contains("Jordan") || $0.contains("London") })
    }

    @Test(arguments: ["occupied", "short", "wrong", "guide", "budget", "block", "secure"])
    func failuresStopBeforeFurtherInput(_ reason: String) async throws {
        let f = FlightFixture([#"{"verdict":"block"}"#])
        f.settings.mode = reason == "guide" ? .guide : .fullAccess
        f.settings.maxSteps = reason == "budget" ? 2 : 3
        f.settings.classifier = reason == "block"
        f.mac.secure = reason == "secure"
        f.mac.formCheck = { label, count in
            if reason == "occupied" || reason == "short" && count > 0 || reason == "wrong" && label == "city" {
                throw FlightError.message("Mismatch")
            }
        }
        _ = try await f.failure(goal)
        let expected: [Action] =
            switch reason {
            case "short": [.type("Jordan")]
            case "wrong": [.type("Jordan"), .key("tab")]
            default: []
            }
        #expect(f.mac.actions == expected)
    }

    @Test func pendingReviewDoesNotFreezeAChangedField() async throws {
        let f = FlightFixture()
        f.mac.formCheck = { _, _ in }
        let card = try await f.approval(goal)
        #expect(card.detail.contains("name"))
        f.mac.formCheck = { _, _ in throw FlightError.message("Changed") }
        f.runner.approve(card)
        #expect(try await f.failure() == "Changed")
        #expect(f.mac.actions.isEmpty)
    }

    @Test func modelCannotAppendSecondFieldWithoutNavigation() async throws {
        let f = FlightFixture([#"{"action":"type","text":"Jordan"}"#, #"{"action":"type","text":"London"}"#])
        f.settings.mode = .fullAccess
        #expect(try await f.failure("Complete my profile").contains("next field"))
        #expect(f.mac.actions == [.type("Jordan")])
    }

    @Test func scrollDistancesHaveBoundsAndDirection() {
        #expect(Command.parse("Scroll down a little.") == .act(.scroll(180, at: nil)))
        #expect(Command.parse("Could you scroll up 300 pixels?") == .act(.scroll(-300, at: nil)))
        #expect(Command.parse("Scroll down 2400px") == .act(.scroll(2400, at: nil)))
        for text in ["Scroll down 2401px", "Scroll down 0px", "Scroll up 1px then stop", "Scroll down -20px"] {
            if case .act(.scroll) = Command.parse(text) { Issue.record("Unexpected scroll for \(text)") }
        }
    }
}
