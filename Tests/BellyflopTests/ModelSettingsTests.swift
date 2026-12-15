import Flight
import Foundation
import Testing

@testable import Bellyflop

struct ModelSettingsTests {
    @Test @MainActor func managedServerKeepsTheConversationCacheOffDisk() {
        let env = Runtime.serverEnvironment(home: URL(filePath: "/example"), models: URL(filePath: "/models"))
        #expect(env["OLLAMA_KV_CACHE_DISK_SIZE"] == "0")
        #expect(env["OLLAMA_NO_CLOUD"] == "1")
        #expect(env["OLLAMA_HOST"] == "127.0.0.1:21438")
        #expect(env["OLLAMA_MODELS"] == "/models")
    }

    @Test func legacyRouteDefaultsToAutomatic() throws {
        let old = #"{"connection":"LM Studio","url":"http://127.0.0.1:1234/v1","model":"qwen3.5:2b"}"#
        var route = try JSONDecoder().decode(Route.self, from: Data(old.utf8))
        #expect(route.reasoning == .automatic)
        #expect(route.model == "qwen3.5:2b")
        let original = route
        route.reasoning = .disabled
        #expect(route != original)
        route.reasoning = .automatic
        #expect(route == original)
    }

    @Test func independentPlannerAndClassifierPreferences() throws {
        var preferences = Preferences()
        preferences.planner = Route(.studio)
        preferences.classifier = Route(.compatible)
        preferences.classifier.url = "https://example.invalid/v1"
        preferences.planner.reasoning = .disabled
        preferences.classifier.reasoning = .serverDefault
        let stored = try JSONEncoder().encode(preferences.persistable)
        let restored = try JSONDecoder().decode(Preferences.self, from: stored)
        #expect(restored.planner.reasoning == .disabled)
        #expect(restored.classifier.reasoning == .serverDefault)
        #expect(restored == preferences)
    }

    @Test func controlsOnlyAppearOnCompatibleRoutes() {
        #expect(Connection.allCases.filter(\.canChooseReasoning) == [.studio, .compatible])
    }

    @Test func requestLimitsByRole() throws {
        let review = Planner.classification(
            goal: "Scroll down", action: .scroll(540, at: nil), app: "Sample", rules: "")
        let planner = try Planner.request(
            goal: "Answer Ready.", preferences: "", scene: Observation(app: "Sample", pid: 0, displayID: 0),
            history: [], guide: true)
        #expect(review.outputLimit == 512)
        #expect(planner.outputLimit == 2048)
    }
}
