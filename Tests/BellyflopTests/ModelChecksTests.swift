import Testing

@testable import Bellyflop

@MainActor struct ModelChecksTests {
    @Test func delayedDiscoveryCannotUndoANewerListOnTheSameServer() {
        let checks = ModelChecks()
        let route = Route()
        let discovery = checks.begin(route)
        let refresh = checks.begin(route)
        #expect(checks.accepts(refresh, for: route))
        #expect(!checks.accepts(discovery, for: route))
        checks.invalidate()
        #expect(!checks.accepts(refresh, for: route))
    }

    @Test func testingLeavesDiscoveryActiveButChangingAccountInvalidatesBoth() {
        let checks = ModelChecks()
        var route = Route(.compatible)
        route.url = "https://example.invalid/v1"
        route.model = "sample"
        let list = checks.begin(route)
        let probe = checks.begin(route, refreshing: false)
        #expect(checks.accepts(list, for: route))
        #expect(checks.accepts(probe, for: route))

        var changed = route
        changed.model = "different"
        #expect(!checks.accepts(probe, for: changed))
        changed = route
        changed.url = "https://example.invalid/second/v1"
        #expect(!checks.accepts(list, for: changed))

        checks.invalidate()
        #expect(!checks.accepts(list, for: route))
        #expect(!checks.accepts(probe, for: route))
    }

    @Test func cancelledCompletionCannotPublishEvenWhenTheRouteStillMatches() async {
        let checks = ModelChecks()
        let route = Route()
        let request = checks.begin(route)
        let result = Task { @MainActor in checks.accepts(request, for: route) }
        result.cancel()
        let accepted = await result.value
        #expect(!accepted)
    }
}
