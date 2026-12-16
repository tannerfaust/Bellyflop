import Testing

@testable import Flight

@MainActor struct NamedStepTests {
    let request =
        "Put Jordan Lee in Full name and New York in City, check the Newsletter box, then click Preview details"
    let steps: [NamedStep] = [
        .enter(FormEntry(label: "Full name", value: "Jordan Lee")),
        .enter(FormEntry(label: "City", value: "New York")),
        .check("Newsletter", true), .press("Preview details"),
    ]

    @Test func naturalRequestsPreserveUserValuesAndOrder() {
        #expect(Command.parse(request) == .workflow(steps))
        for phrase in [
            "Could you set Full name to Jordan Lee and fill in the City field with New York?",
            "Enter Jordan Lee in Full name, then put New York into City.",
            "Use Jordan Lee for Full name and New York for City",
            "Fill out this form: my Full name is Jordan Lee, City is New York",
        ] {
            #expect(Command.parse(phrase) == .workflow(Array(steps.prefix(2))), "\(phrase)")
        }
        #expect(
            Command.parse("Uncheck the Email updates checkbox") == .workflow([.check("Email updates", false)]))
        #expect(Command.parse("Type " + request) == .act(.type(request)))
    }

    @Test func namedBrowserNeverFallsBackToAnotherApp() async throws {
        let goal = "In Safari, " + request
        #expect(Command.parse(goal) == .workflow(steps, browser: .safari))
        #expect(Command.parse("On Google Chrome " + request) == .workflow(steps, browser: .chrome))
        #expect(Command.parse("Type " + goal) == .act(.type(goal)))
        #expect(Command.parse("In Safari, " + request + " unless cancelled").workflowBrowser == nil)
        let f = FlightFixture()
        f.settings.mode = .fullAccess
        #expect(try await f.failure(goal).contains("Safari"))
        #expect(f.mac.pins == 0 && f.mac.captures.isEmpty && f.mac.actions.isEmpty)
    }

    @Test func ambiguousPhrasesNeverStartADirectWorkflow() {
        for phrase in [
            "Don't " + request, request + " if ready", "Put one in Name and two in name",
            "Use Command-F to look for Lantern in this window", "Put it in the Notes field",
            "Put “Jordan and click Send” in Name", "Put A in Name then click Save then click Buy",
            "Put A in Name\nthen click Save", "Put A in Name or City", "Put Chrome in front",
            "Enter “hello” in the active field", "Put A in Name unless already filled", "Check the weather",
            "Put A in Name then click Send unless I say no",
        ] {
            if case .workflow = Command.parse(phrase) { Issue.record("Unexpected workflow: \(phrase)") }
        }
    }

    @Test func workflowBlocksBeforeInputWhenGuideBudgetOrClassifierRefuses() async throws {
        for condition in ["guide", "budget", "classifier"] {
            let f = FlightFixture([#"{"verdict":"block"}"#])
            f.settings.mode = condition == "guide" ? .guide : .fullAccess
            f.settings.maxSteps = condition == "budget" ? 3 : 4
            f.settings.classifier = true
            _ = try await f.failure(request)
            #expect(f.mac.actions.isEmpty)
            #expect(f.model.requests.count == (condition == "classifier" ? 1 : 0))
        }
    }

    @Test func noExtraStepsOrDisclosureWhenTargetDisappears() async throws {
        let f = FlightFixture()
        f.settings.mode = .fullAccess
        f.mac.blockStep = steps[1]
        #expect(try await f.failure(request).contains("Step 2 of 4"))
        #expect(f.mac.actions == [.named(steps[0])])
        #expect(!f.runner.history.joined().contains("Jordan"))
        #expect(f.mac.captures.allSatisfy { !$0.ocr && !$0.image })
        #expect(Policy.decision(.named(steps[0]), mode: .fullAccess, direct: false) == .block)
    }

    @Test func checkerSeesTheRelevantStepAndCanStopAfterPartialProgress() async throws {
        let f = FlightFixture([#"{"verdict":"allow"}"#, #"{"verdict":"block"}"#])
        f.settings.mode = .fullAccess
        f.settings.classifier = true
        f.settings.rules = "Do not edit City"
        #expect(try await f.failure(request).contains("classifier"))
        #expect(f.mac.actions == [.named(steps[0])])
        let review = try #require(f.model.requests.last)
        #expect(review.review && review.jpeg == nil && review.prompt.contains("step 2 of 4"))
        #expect(review.system.contains(f.settings.rules))
    }
}
