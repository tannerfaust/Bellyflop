import Foundation
import Testing

@testable import Flight

@MainActor struct EverydayCommandsTests {
    @Test func noApplicationControlInGuide() async throws {
        let f = FlightFixture()
        f.settings.mode = .guide
        for request in ["Search for Coral", "Can you open Safari?", "Type: hello"] {
            #expect(try await f.failure(request).contains("Guide"))
        }
        #expect(f.mac.actions.isEmpty && f.model.requests.isEmpty)
    }

    @Test(arguments: [Mode.review, Mode.assist])
    func insufficientClassifierBudgetStopsBeforeOpeningFind(_ mode: Mode) async throws {
        let f = FlightFixture([#"{"action":"answer","text":"OK"}"#, #"{"verdict":"allow"}"#])
        defer { f.runner.stop() }
        f.settings.mode = mode
        f.settings.maxCalls = 2
        f.settings.classifier = true
        try #require(try await f.next("First question") == .done("OK"))
        let failure = try await f.failure("Search for Coral")
        #expect(failure.contains("two classifier requests"))
        #expect(f.runner.calls == 1 && f.model.requests.map(\.review) == [false])
        #expect(f.mac.actions.isEmpty && f.yielded == 0)
    }

    @Test func searchRequiresASeparateReviewOfEachStep() async throws {
        let f = FlightFixture()
        let find = try await f.approval("Search this page for Coral")
        #expect(find.detail == "Press cmd+f")
        #expect(f.mac.actions.isEmpty)
        f.runner.approve(find)
        let text = try await f.approval()
        #expect(text.detail == "Type “Coral”" && f.mac.actions == [.key("cmd+f")])
        f.runner.approve(find)
        #expect(f.runner.phase == .approval(text))
        f.runner.approve(text)
        guard case .done = try await f.next() else {
            Issue.record("Expected an in-app search")
            return
        }
        #expect(f.mac.actions == [.key("cmd+f"), .type("Coral")])
        #expect(f.model.requests.isEmpty)
        #expect(!f.runner.history.joined().contains("Coral"))
    }

    @Test func anAppSwitchBeforeFirstObservationCannotRedirectTyping() async throws {
        for request in ["Type secret", "Search for secret", "Press cmd+f"] {
            let f = FlightFixture()
            f.settings.classifier = true
            f.mac.beforeFrame = { [weak mac = f.mac] in mac?.pid = 43 }
            f.runner.submit(request, settings: f.settings)
            guard case .failed(let message) = try await f.next() else {
                Issue.record("The old request reached review")
                return
            }
            #expect(message.contains("changed"))
            #expect(f.mac.actions.isEmpty && f.model.requests.isEmpty)
        }
    }

    @Test func searchStopsIfTheWindowChangesOrTheFieldIsProtected() async throws {
        for field in [
            Observation(app: "Other", pid: 15, displayID: 7),
            Observation(app: "Editor", pid: 42, displayID: 8),
            Observation(app: "Editor", pid: 42, displayID: 7, secure: true),
        ] {
            let f = FlightFixture()
            f.mac.findField = field
            let approval = try await f.approval("Search for Coral")
            f.runner.approve(approval)
            #expect(try await f.failure().contains("changed"))
            #expect(f.mac.actions == [.key("cmd+f")])
        }
    }

    @Test func anIgnoredFindShortcutCannotAuthorizeTyping() async throws {
        let f = FlightFixture()
        f.mac.findUnchanged = true
        let find = try await f.approval("Search for Coral")
        f.runner.approve(find)
        #expect(try await f.failure().contains("No new Find field"))
        #expect(f.mac.actions == [.key("cmd+f")])
        #expect(f.model.requests.isEmpty)
    }

    @Test func missingFieldPrecedesReviewAndExternalClassifier() async throws {
        let f = FlightFixture()
        f.settings.classifier = true
        f.mac.noField = true
        #expect(try await f.failure("Type hello").contains("Click a text field"))
        #expect(f.model.requests.isEmpty && f.mac.actions.isEmpty)
    }
}
