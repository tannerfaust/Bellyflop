import Foundation
import Testing

@testable import Flight

@MainActor struct DirectPreflightTests {
    @Test(arguments: [Sight.off, .text, .vision])
    func guideExplainsBlockedControlsWithoutReadingTheScreen(_ sight: Sight) async throws {
        let f = FlightFixture()
        f.settings.mode = .guide
        f.settings.sight = sight
        f.settings.classifier = true
        f.mac.labels = "[200,300] Save"
        for request in ["Click Save", "Search for Coral", "Type: hello", "Open Notes"] {
            #expect(try await f.failure(request).contains("Guide"))
        }
        #expect(f.mac.pins == 0 && f.mac.captures.isEmpty)
        #expect(f.model.requests.isEmpty && f.mac.actions.isEmpty && f.yielded == 0)
    }

    @Test func invalidInputAndImpossibleFindNeverPinTheField() async throws {
        let f = FlightFixture()
        let longText = String(repeating: "x", count: 4001)
        #expect(try await f.failure("Type " + longText).contains("4,000"))
        #expect(try await f.failure("Search for " + longText).contains("4,000"))
        f.settings.maxSteps = 1
        #expect(try await f.failure("Search for Coral").contains("two steps"))
        f.settings.maxSteps = 2
        f.settings.classifier = true
        f.settings.maxCalls = 1
        #expect(try await f.failure("Search for Coral").contains("two classifier requests"))
        #expect(f.mac.pins == 0 && f.mac.captures.isEmpty)
        #expect(f.model.requests.isEmpty && f.mac.actions.isEmpty)
    }

    @Test func exhaustedClassifierBudgetSkipsFocusAndOCR() async throws {
        let f = FlightFixture([#"{"action":"answer","text":"OK"}"#])
        f.settings.maxCalls = 1
        f.settings.classifier = true
        f.settings.sight = .text
        f.mac.labels = "[200,300] Save"
        try #require(try await f.next("First question") == .done("OK"))
        #expect(try await f.failure("Type: hello").contains("limit"))
        #expect(try await f.failure("Click Save").contains("limit"))
        #expect(f.mac.pins == 0 && f.mac.captures.count == 1)
        #expect(f.model.requests.count == 1 && f.mac.actions.isEmpty)
    }

    @Test func refusedReplacementRevokesPriorReview() async throws {
        let f = FlightFixture()
        let previous = try await f.approval("Type original")
        #expect(f.mac.pins == 1 && f.mac.captures.count == 1)
        f.settings.mode = .guide
        #expect(try await f.failure("Click Save").contains("Guide"))
        f.runner.approve(previous)
        guard case .failed = f.runner.phase else {
            Issue.record("The previous review should have been withdrawn")
            return
        }
        #expect(f.mac.actions.isEmpty && f.yielded == 0)
        #expect(f.mac.pins == 1 && f.mac.captures.count == 1)
    }
}
