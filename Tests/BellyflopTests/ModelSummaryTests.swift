import Flight
import Testing

@testable import Bellyflop

@MainActor struct ModelSummaryTests {
    @Test func aRuntimeIsNotEvidenceThatWeightsAreInstalled() {
        let route = Route()
        #expect(ModelSummary.route(route, installed: false).detail == "Set up on this Mac · No API key")
        #expect(ModelSummary.route(route, installed: true).detail == "Selected on this Mac · No API key")
        let missing = ModelSummary.route(route, installed: true, models: ["different"])
        #expect(missing.detail == "Set up on this Mac · No API key")
        let ready = ModelSummary.route(route, installed: true, models: [route.model])
        #expect(ready.detail == "Installed on this Mac · No API key")
        #expect(ready.name == route.model)
    }

    @Test func managedAndThirdPartyServersDoNotMakeTheSamePrivacyClaim() {
        var invalid = Route()
        invalid.url = "https://example.org"
        #expect(ModelSummary.route(invalid, installed: true).detail.contains("Check the address"))
        for kind in [Connection.ollama, .studio] {
            let external = ModelSummary.route(Route(kind), installed: true)
            #expect(external.detail.contains("May forward"))
        }
        for kind in [Connection.openAI, .anthropic] {
            let remote = ModelSummary.route(Route(kind), installed: false)
            #expect(remote.detail.contains(Route(kind).host))
            #expect(remote.detail.hasSuffix("API key required"))
        }
    }

    @Test func malformedAndCustomAddressesDoNotExposePathsOrCredentials() {
        var route = Route(.compatible)
        route.url = "https://example.org:8888/private/v1"
        let summary = ModelSummary.route(route, installed: false)
        #expect(summary.detail == "example.org:8888 · Check server key requirements")
        route.url = "https://name:secret@example.org/v1"
        #expect(ModelSummary.route(route, installed: true).detail == "Check the address in Models")
    }

    @Test func liveUsesItsOwnEngineAndInstallationState() {
        #expect(ModelSummary.live(.local, installed: false).detail == "Set up on this Mac · No API key")
        #expect(ModelSummary.live(.local, installed: true).detail == "Installed on this Mac · No API key")
        #expect(ModelSummary.live(.google, installed: true).detail == "Google · API key required")
    }

    @Test func examplesAreEditableDraftsWithoutInvokingAModelOrAnAction() {
        let app = AppModel(preview: true)
        var opens = 0
        app.openPanel = { opens += 1 }
        let samples = ["Type Hello", "Open Calculator", "What is 17 times 19?", "Note Take a break"]
        for sample in samples {
            app.tryExample(sample)
            #expect(app.draft == sample && app.phase == .idle && app.calls == 0)
            #expect(Command.parse(sample) != .model)
        }
        #expect(opens == samples.count)
        #expect(Command.parse("Type Hello") == .act(.type("Hello")))
    }
}
