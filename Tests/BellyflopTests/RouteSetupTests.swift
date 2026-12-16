import Flight
import Testing

@testable import Bellyflop

@MainActor @Suite(.timeLimit(.minutes(1))) struct RouteSetupTests {
    @Test(arguments: Connection.allCases)
    func modelValidationUsesTheSelectedProvider(_ connection: Connection) {
        let app = AppModel(preview: true)
        app.installed = true
        var route = Route(connection)
        if connection == .compatible { route.url = "https://example.invalid/v1" }
        route.model = " \tsample:1\n"
        app.modelsRoute = route
        app.modelList = connection == .managed ? ["sample:1"] : []
        #expect(!app.needsSetup(route))
        for id in ["", " \t\u{00a0}\n", "a\nb", String(repeating: "a", count: 257)] {
            route.model = id
            #expect(app.needsSetup(route))
        }
        route.model = "sample:cloud"
        #expect(app.needsSetup(route) == !route.remote)
        route.model = "sample:1"
        route.url = " \t\n"
        #expect(app.needsSetup(route))
    }

    @Test func managedAvailabilityNeedsMatchingEvidence() {
        let app = AppModel(preview: true)
        let route = Route()
        app.installed = false
        #expect(app.needsSetup(route))
        app.installed = true
        #expect(!app.needsSetup(route))
        app.modelsRoute = Route(.ollama)
        #expect(!app.needsSetup(route))
        app.modelsRoute = route
        #expect(app.needsSetup(route))
        app.modelList = [route.model]
        #expect(!app.needsSetup(route))
    }

    @Test(arguments: ["  Find: invoice  ", "Type invoice", "Scroll down", "Launch Calendar"])
    func invalidCheckKeepsTypedControl(_ text: String) {
        let app = AppModel(preview: true)
        app.runner = Runner(computer: Pad(), model: app.inference)
        app.currentTarget = { VoiceTarget(pid: 42, displayID: 1) }
        app.preferences.useClassifier = true
        app.preferences.classifier = Route(.openAI)
        app.preferences.classifier.model = " \t "
        app.editDraft(text)
        app.submitDraft()
        defer { app.runner.stop() }
        #expect(app.runner.phase == .idle)
        #expect(app.draft.utf8.elementsEqual(text.utf8))
        #expect(app.draftHint?.recovery == .classifier)
        #expect(app.runner.calls == 0)
    }

    @Test(arguments: [true, false])
    func speechChecksTheRequiredRoleBeforeSharing(review: Bool) async throws {
        let app = AppModel(preview: true)
        let pad = Pad()
        app.runner = Runner(computer: pad, model: app.inference)
        let events = AsyncStream.makeStream(of: Phase.self)
        app.runner.onPhase = { [weak app] phase in
            app?.phase = phase
            if case .running = phase { return }
            events.continuation.yield(phase)
        }
        defer { app.runner.stop() }
        var invalid = Route(.openAI)
        invalid.model = ""
        app.preferences.sight = .text
        app.preferences.useClassifier = review
        if review {
            app.preferences.classifier = invalid
            app.submit("Scroll down")
        } else {
            app.preferences.planner = invalid
            app.submit("Explain these project notes")
        }
        var iterator = events.stream.makeAsyncIterator()
        guard case .failed = try #require(await iterator.next()) else {
            Issue.record("Expected setup before any approval.")
            return
        }
        #expect(app.failureRecovery == (review ? .classifier : .models))
        #expect(app.runner.calls == 0)
        #expect(pad.observations == 0)
    }

    private final class Pad: Computer {
        var observations = 0
        func clear() {}
        func observe(image: Bool, ocr: Bool) async throws -> Observation {
            observations += 1
            return Observation(app: "Pad", pid: 42, displayID: 1)
        }
        func perform(_ action: Action, on scene: Observation, pace: Pace) async throws {
            Issue.record("Unexpected action.")
        }
    }
}
