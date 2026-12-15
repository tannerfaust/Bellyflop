import Flight
import Testing

@Suite("Guide menu ambiguity")
struct GuideAmbiguityTests {
    @Test(arguments: [
        ("Save", "Save ⌘S"), ("Save As", "Save As… ⇧⌘S"),
        ("Open", "Open…\t⌘O"), ("New Tab", "New\u{a0}Tab  ⌘T"),
        ("Preferences", "Preferences... ⌘,"),
    ])
    func shortcutCanBlockButNeverAuthorize(_ title: String, _ menu: String) {
        for rows in [
            "[5,8] \(title)\n[9,10] \(menu)",
            "[9,10] \(menu)\n[5,8] \(title)",
        ] {
            let map = LabelMap(rows)
            #expect(map.matches(title, exact: false) == map.entries)
            #expect(map.matches(title, exact: true).map(\.center) == [Point(5, 8)])
        }
        let menuOnly = LabelMap("[9,10] \(menu)")
        #expect(menuOnly.matches(title, exact: true).isEmpty)
    }

    @Test func distinctTitlesAndProseDoNotHideTheExactControl() {
        let map = LabelMap("[9,10] Save As… ⇧⌘S\n[5,8] Save\n[1,1] Save ⌘S to continue")
        #expect(map.matches("Save", exact: false).map(\.center) == [Point(5, 8)])
        let partial = LabelMap("[9,10] Save ⌘S\n[1,1] Save All")
        #expect(partial.matches("Save", exact: false) == partial.entries)
        #expect(partial.matches("Save", exact: true).isEmpty)
    }

    @MainActor @Test func guideStopsBeforeMarkingOrCallingThePlanner() async throws {
        let fixture = FlightFixture()
        defer { fixture.runner.stop() }
        fixture.settings.mode = .guide
        fixture.settings.sight = .text
        fixture.settings.destination = "planner.invalid"
        fixture.mac.labels = "[138,257] Save\n[843,818] Save ⌘S"
        #expect(try await fixture.failure("Point to Save").contains("Several"))
        #expect(fixture.mac.captures.count == 1)
        #expect(fixture.mac.actions.isEmpty && fixture.model.requests.isEmpty)
    }
}
