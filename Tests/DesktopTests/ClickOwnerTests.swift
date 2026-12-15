import Flight
import Testing

@testable import Desktop

@MainActor struct ClickOwnerTests {
    private struct App: Equatable {
        let pid: Int
        let launch: Int
    }

    @Test func everyClickMustBelongToTheReviewedApplication() throws {
        let reviewed = App(pid: 17, launch: 1)
        let other = App(pid: 29, launch: 1)
        let replacement = App(pid: 17, launch: 2)
        let p = Point(200, 500)
        for action in [
            Action.click(p, count: 1, right: false), .click(p, count: 1, right: true),
            .click(p, count: 2, right: false),
        ] {
            try Focus.validateOwner(for: action, expected: reviewed, hit: reviewed)
            for hit in [other, replacement] {
                #expect(throws: DesktopError.stale) {
                    try Focus.validateOwner(for: action, expected: reviewed, hit: hit)
                }
            }
        }
    }

    @Test func thisCheckDoesNotRestrictDragDestinations() throws {
        try Focus.validateOwner(
            for: .drag(Point(50, 20), Point(400, 60)), expected: App(pid: 17, launch: 1),
            hit: App(pid: 29, launch: 1))
    }
}
