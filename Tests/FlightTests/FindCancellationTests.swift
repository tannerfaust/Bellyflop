import Testing

@testable import Flight

@MainActor struct FindCancellationTests {
    @Test(arguments: ["Find: red and blue", "Check this report"])
    func stopAtCompletedShortcutCannotRestartFieldLookup(_ goal: String) async throws {
        let f = FlightFixture([#"{"action":"key","text":"cmd+f"}"#])
        let review = try await f.approval(goal)
        f.runner.onAction = { [weak runner = f.runner] action in
            if action == .key("cmd+f") { runner?.stop() }
        }
        f.runner.approve(review)
        #expect(try await f.next() == .idle)
        #expect(f.runner.phase == .idle)
        #expect(f.mac.actions == [.key("cmd+f")])
    }
}
