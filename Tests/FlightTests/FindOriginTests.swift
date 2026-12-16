import Testing

@testable import Flight

@MainActor struct FindOriginTests {
    enum Move: CaseIterable { case alreadyGone, sharing, budget, reply, unchanged }

    private final class Page: Computer {
        var visible = true
        var field = false
        var actions = [Action]()

        func clear() {}

        func observe(image: Bool, ocr: Bool) async throws -> Observation {
            Observation(app: "Page", pid: 31, displayID: 2)
        }

        func checkFindOrigin(on scene: Observation, afterWait: Bool) throws {
            if !visible { throw FlightError.message("Different window") }
        }

        func checkTypingTarget(on scene: Observation) throws {
            if !field { throw FlightError.message("No text box on this page") }
        }

        func perform(_ action: Action, on scene: Observation, pace: Pace) async throws {
            actions.append(action)
        }

        func observeFindField(after scene: Observation) async throws -> Observation {
            guard actions.last == .key("cmd+f") else { throw FlightError.message("Missing shortcut") }
            field = true
            return scene
        }
    }

    @Test(arguments: Move.allCases)
    func checkThePageBeforeSharingTheQuery(_ move: Move) async throws {
        let page = Page()
        let model = TestReasoner()
        let runner = Runner(computer: page, model: model)
        let events = AsyncStream.makeStream(of: Phase.self)
        runner.onPhase = { events.continuation.yield($0) }
        defer { runner.stop() }
        var settings = Settings()
        settings.classifier = true
        settings.classifierSharing = .remote("example.invalid")
        settings.maxCalls = 4
        model.suspended = {
            if move == .reply {
                await Task.yield()
                page.visible = false
            }
            return Reply(#"{"verdict":"allow"}"#)
        }

        func next() async throws -> Phase {
            for await event in events.stream {
                if case .running = event { continue }
                return event
            }
            throw FlightError.message("Missing result")
        }

        // Reach the first Find budget pause with an existing checker grant.
        if move == .budget {
            for _ in 0..<2 {
                runner.submit("Scroll down", settings: settings)
                var result = try await next()
                if case .approval(let grant) = result {
                    try #require(grant.kind == .sharing)
                    runner.approve(grant)
                    result = try await next()
                }
                try #require(result == .done(Action.scroll(540, at: nil).summary))
            }
            page.actions.removeAll()
        }
        let prior = runner.calls
        if move == .alreadyGone { page.visible = false }
        runner.submit("Find: coffee and tea", settings: settings)
        var result = try await next()
        if move != .alreadyGone {
            guard case .approval(let grant) = result else { throw FlightError.message("Missing grant") }
            try #require(grant.kind == (move == .budget ? .budget : .sharing))
            if move == .sharing || move == .budget { page.visible = false }
            runner.approve(grant)
            result = try await next()
        }
        if move == .unchanged {
            for _ in 0..<2 {
                guard case .approval(let step) = result else { throw FlightError.message("Missing step") }
                try #require(step.kind == .action)
                runner.approve(step)
                result = try await next()
            }
            try #require(result == .done("Entered the search text."))
            try #require(page.actions == [.key("cmd+f"), .type("coffee and tea")])
        } else {
            try #require(result == .failed("Different window"))
            try #require(runner.calls == prior + (move == .reply ? 1 : 0))
            try #require(model.requests.count == runner.calls && page.actions.isEmpty)
        }
    }
}
