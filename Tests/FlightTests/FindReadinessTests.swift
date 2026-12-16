import Testing

@testable import Flight

@MainActor struct FindReadinessTests {
    private final class Checker: Reasoner {
        var available = true
        func validate(review: Bool) throws {
            if review && !available { throw FlightError.message("Checker unavailable.") }
        }
        func predict(_ request: Request) async throws -> Reply {
            Reply(#"{"verdict":"allow"}"#)
        }
    }

    @Test(arguments: [Mode.review, .assist])
    func missingSecondCheckStopsBeforeCommandF(_ mode: Mode) async throws {
        let mac = TestComputer()
        let checker = Checker()
        let runner = Runner(computer: mac, model: checker)
        var settings = Settings()
        settings.classifier = true
        settings.mode = mode
        let events = AsyncStream.makeStream(of: Phase.self)
        runner.onPhase = { events.continuation.yield($0) }
        if mode == .assist {
            runner.yieldFocus = { checker.available = false }
        }
        runner.submit("Find: lime and lemon", settings: settings)
        for await state in events.stream {
            switch state {
            case .running: continue
            case .approval(let card):
                try #require(mode == .review && card.kind == .action)
                checker.available = false
                runner.approve(card)
            default:
                try #require(state == .failed("Checker unavailable."))
                try #require(runner.calls == 1 && !runner.inputStarted)
                try #require(mac.actions.isEmpty)
                return
            }
        }
        Issue.record("Missing terminal phase")
    }
}
