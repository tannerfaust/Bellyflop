import Flight
import Testing

@Suite("Conflicting Guide titles")
struct GuideTitleConflictTests {
    @Test(arguments: [
        ("Print", "Print…"), ("Open", "Open …"), ("Page Setup", "Page\tSetup…"),
        ("Print", "Print…⌘P"), ("Close Tab", "Close Tab⌘W"), ("Redo", "Redo ⇧ ⌘ Z"),
        ("Help", "Help ⌘?"), ("Back", "Back ⌘["),
    ])
    func twoPlausibleControlsRequireClarification(_ title: String, _ alternate: String) {
        for rows in [
            "[10,20] \(title)\n[80,90] \(alternate)",
            "[80,90] \(alternate)\n[10,20] \(title)",
        ] {
            let labels = LabelMap(rows)
            #expect(labels.matches(title, exact: false) == labels.entries)
            #expect(labels.matches(title, exact: true).map(\.center) == [Point(10, 20)])
        }
    }

    @Test func literalPunctuationAndDistinctMenuNamesRemainSpecific() {
        let labels = LabelMap("[10,20] Open\n[30,40] Open Recent…\n[50,60] Open ⌘O to choose a file")
        #expect(labels.matches("Open", exact: false).map(\.center) == [Point(10, 20)])
        let specific = LabelMap("[10,20] Open\n[30,40] Open…")
        #expect(specific.matches("Open…", exact: false).map(\.center) == [Point(30, 40)])
        let partial = LabelMap("[10,20] Open…\n[30,40] Open Recent")
        #expect(partial.matches("Open", exact: false) == partial.entries)
        #expect(partial.matches("Open", exact: true).isEmpty)
    }

    @MainActor @Test func noMarkOrPlannerWhenPlainTitleCompetesWithMenuItem() async throws {
        let f = FlightFixture()
        defer { f.runner.stop() }
        f.settings.mode = .guide
        f.settings.sight = .text
        f.settings.destination = "planner.invalid"
        f.mac.labels = "[156,120] Print\n[837,834] Print…"
        #expect(try await f.failure("Point to Print").contains("Several"))
        #expect(f.mac.captures.count == 1)
        #expect(f.mac.actions.isEmpty && f.model.requests.isEmpty)
    }
}
