import Flight
import Testing

@testable import Bellyflop

@MainActor struct MixedModelSetupTests {
    @Test(arguments: [true, false])
    func changingAnAccountCannotMakeAMissingBuiltInModelReady(_ check: Bool) {
        let app = AppModel(preview: true)
        let local = Route()
        var api = Route(.compatible)
        api.url = "https://example.invalid/v1"
        api.model = "example"
        app.preferences.planner = check ? api : local
        app.preferences.classifier = check ? local : api
        app.preferences.useClassifier = true
        app.installed = true
        app.modelsRoute = local
        app.modelList = ["different-model"]
        app.changeModelKey {}
        #expect(app.needsSetup(local))
        #expect(!app.needsSetup(api))
    }

    @Test func refreshSeparatesManagedAvailabilityFromAccountAndServerLists() {
        let app = AppModel(preview: true)
        app.installed = true
        let local = Route()
        var server = Route(.ollama)
        server.url = local.url
        var other = local
        other.url = "http://127.0.0.1:11434"
        let account = Route(.openAI)

        app.updateModels([], for: local)
        app.updateModels([local.model], for: server)
        app.updateModels(["account-only"], for: account)
        #expect(app.needsSetup(local))
        #expect(app.listedModels(for: local) == [])
        #expect(app.listedModels(for: other) == nil)
        #expect(app.listedModels(for: server) == nil)
        #expect(app.listedModels(for: account) == ["account-only"])
        app.changeModelKey {}
        #expect(app.listedModels(for: account) == nil)
        #expect(app.needsSetup(local))

        app.updateModels([local.model], for: local)
        app.updateModels([], for: account)
        #expect(!app.needsSetup(local))
        app.updateModels([], for: local)
        #expect(app.needsSetup(local))
    }
}

@MainActor struct ManagedModelChangeTests {
    @Test func installedSummaryMatchesTheValidatedID() {
        var local = Route()
        local.model = "  model:2b  "
        let summary = ModelSummary.route(local, installed: true, models: ["model:2b"])
        #expect(summary.name == "model:2b" && summary.detail.contains("Installed"))
    }

    @Test(arguments: [true, false])
    func completedChangeSurvivesAnInterruptedListing(_ present: Bool) {
        let app = AppModel(preview: true)
        app.installed = true
        let local = Route()
        var other = local
        other.model = "other:2"
        app.updateModels(present ? [other.model] : [local.model, other.model], for: local)
        let check = app.inference.modelChecks.begin(local)
        app.recordManagedModel(check, present: present)
        #expect(app.needsSetup(local) != present)
        #expect(!app.needsSetup(other))
        #expect(app.modelsRoute == nil && app.modelList.isEmpty)

        app.updateModels(present ? [] : [local.model], for: local)
        #expect(app.needsSetup(local) == present)
    }

    @Test func aTestOfOneModelDoesNotEstablishACompleteInventory() {
        let app = AppModel(preview: true)
        let route = Route()
        app.recordManagedModel(app.inference.modelChecks.begin(route), present: true)
        #expect(app.listedModels(for: route) == nil)
    }

    @Test func staleOrExternalResultsCannotRestoreAMissingManagedModel() {
        let app = AppModel(preview: true)
        app.installed = true
        let local = Route()
        var server = Route(.ollama)
        server.url = local.url
        app.updateModels([], for: local)
        let stale = app.inference.modelChecks.begin(local)
        let external = app.inference.modelChecks.begin(server)
        app.recordManagedModel(stale, present: true)
        app.recordManagedModel(external, present: true)
        #expect(app.needsSetup(local))
        let account = Route(.openAI)
        app.updateModels(["account"], for: account)
        app.recordManagedModel(app.inference.modelChecks.begin(local), present: true)
        #expect(!app.needsSetup(local))
        #expect(app.listedModels(for: account) == ["account"])
    }
}
