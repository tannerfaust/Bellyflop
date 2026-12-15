import Flight
import Foundation
import Testing

@testable import Desktop

@MainActor
@Suite("Guide mark preflight")
struct MarkPreflightTests {
    private let scene = Observation(app: "Editor", pid: 41, displayID: 2, text: "500,500 Save")
    private let pointer = Mark(.pointer, at: Point(500, 500))

    @Test func inactiveDesktopCannotDraw() async {
        let desktop = MacDesktop()
        await #expect(throws: DesktopError.inactive) {
            try await desktop.perform(.mark(pointer), on: scene, pace: .fast)
        }
    }

    @Test func screenOffDoesNotRequestPixels() async throws {
        let off = Observation(app: "Editor", pid: 41, displayID: 2)
        let source = MacDesktop.MarkSource(scene: off, screenBacked: false)
        var events = [String]()
        try await source.draw(
            Mark(.note, at: Point(100, 200), text: "Here"), on: off,
            check: { events.append("check") }, verify: { _ in events.append("capture") },
            add: { events.append("draw") })
        #expect(events == ["check", "draw"])
    }

    @Test func replacingTheObservationCannotAuthorizeAnOldMark() async {
        let off = Observation(app: "Editor", pid: 41, displayID: 2)
        let changed = Observation(app: "Editor", pid: 41, displayID: 2, text: "500,500 Delete")
        let first = Observation(app: "Editor", pid: 41, displayID: 2, jpeg: Data([1]))
        let second = Observation(app: "Editor", pid: 41, displayID: 2, jpeg: Data([2]))
        for (newer, older, backed) in [(off, scene, false), (changed, scene, true), (second, first, true)] {
            let source = MacDesktop.MarkSource(scene: newer, screenBacked: backed)
            await #expect(throws: DesktopError.stale) {
                try await source.draw(
                    pointer, on: older, check: { Issue.record("Read stale focus") },
                    verify: { _ in Issue.record("Read stale pixels") }, add: { Issue.record("Drew stale mark") }
                )
            }
        }
    }

    @Test func scopeChangesDuringRefreshStopBeforeDrawing() async {
        let source = MacDesktop.MarkSource(scene: scene, screenBacked: true)
        var events = [String]()
        await #expect(throws: DesktopError.stale) {
            try await source.draw(
                pointer, on: scene,
                check: {
                    events.append("check")
                    if events.contains("refresh") { throw DesktopError.stale }
                },
                verify: { _ in events.append("refresh") }, add: { events.append("draw") })
        }
        #expect(events == ["check", "refresh", "check"])
    }

    @Test func aSketchChecksEachMarkIncludingTheBoxCenter() async throws {
        let source = MacDesktop.MarkSource(scene: scene, screenBacked: true)
        let left = Point(300, 477)
        let right = Point(700, 523)
        let box = Mark(.box, at: left, to: right)
        var probes = [[Point]]()
        var drawn = [Mark]()
        func draw(_ mark: Mark) async throws {
            try await source.draw(
                mark, on: scene, check: {},
                verify: { points in
                    probes.append(points)
                    if probes.count == 2 && points.contains(pointer.start) { throw DesktopError.changed }
                }, add: { drawn.append(mark) })
        }
        try await draw(pointer)
        await #expect(throws: DesktopError.changed) { try await draw(box) }
        #expect(probes == [[pointer.start], [left, pointer.start, right]])
        #expect(drawn == [pointer])
    }

    @Test func cancellationWinsEvenIfTheRefreshReturnsSuccess() async {
        let source = MacDesktop.MarkSource(scene: scene, screenBacked: true)
        let attempt = Task {
            try await source.draw(
                pointer, on: scene, check: {},
                verify: { _ in withUnsafeCurrentTask { $0?.cancel() } },
                add: { Issue.record("Drew after cancellation") })
        }
        await #expect(throws: CancellationError.self) { try await attempt.value }
    }
}
