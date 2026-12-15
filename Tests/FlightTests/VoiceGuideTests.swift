import Foundation
import Testing

@testable import Flight

@MainActor
@Suite("Spoken Guide", .timeLimit(.minutes(1)))
struct VoiceGuideTests {
    private let target = VoiceTarget(pid: 42, displayID: 7)

    private func frame(_ label: String, pid: Int32 = 42, screen: UInt32 = 7, secure: Bool = false)
        -> Observation
    {
        Observation(
            app: "Editor", pid: pid, displayID: screen, jpeg: Data([88, 89]),
            text: "[317,289] \(label)\n[55,842] Back", secure: secure)
    }

    @Test func earlierTextIsBoundedAndDropsCoordinates() {
        var labels = EarlierLabels(target: target)
        for label in ["One", "Two", "Three", "Four", "Four"] { labels.append(frame(label)) }
        #expect(labels.samples.map { $0.first } == ["One", "Three", "Four"])
        let delta = labels.changes(before: frame("Four"))
        #expect(delta.contains("One\nThree"))
        #expect(!delta.contains("Four") && !delta.contains("317") && !delta.contains("Back"))
        #expect(labels.changes(before: frame("Four", pid: 99)).isEmpty)
        #expect(labels.changes(before: frame("Four", screen: 88)).isEmpty)
        #expect(labels.changes(before: frame("Four", secure: true)).isEmpty)
    }

    @Test func stoppedSampleCannotArriveInAnotherTurn() async throws {
        let mac = TestComputer()
        let gate = AsyncStream.makeStream(of: CheckedContinuation<Void, Never>.self)
        var pending = gate.stream.makeAsyncIterator()
        mac.beforeFrame = {
            await withCheckedContinuation { gate.continuation.yield($0) }
        }
        let guide = VoiceGuide(computer: mac)
        var activity = [Bool]()
        guide.onActivity = { activity.append($0) }
        guide.start(at: target)
        let old = try #require(await pending.next())
        let discarded = guide.finish()
        #expect(discarded?.samples.isEmpty == true)
        guide.start(at: target)
        let current = try #require(await pending.next())
        mac.labels = "[317,289] Stale"
        old.resume()
        await Task.yield()
        let pendingTurn = guide.finish()
        current.resume()
        #expect(pendingTurn?.samples.isEmpty == true)
        #expect(activity == [true, false, true, false])
        #expect(mac.captures == Array(repeating: .init(image: false, ocr: true), count: 2))
        #expect(mac.endedAt == [1, 2])
        #expect(guide.finish() == nil)
    }

    @Test func secureFrameDiscardsSamplesAndStopsCapture() async {
        let mac = TestComputer()
        mac.secure = true
        mac.labels = "[142,180] Private"
        let guide = VoiceGuide(computer: mac)
        let events = AsyncStream.makeStream(of: Bool.self)
        guide.onActivity = { events.continuation.yield($0) }
        var changes = events.stream.makeAsyncIterator()
        guide.start(at: target)
        #expect(await changes.next() == true)
        #expect(await changes.next() == false)
        #expect(guide.finish() == nil)
        #expect(mac.endedAt == [1])
    }

    @Test func onlyLocalGuideGetsEarlierLabelsOnce() async throws {
        for (mode, sight, remote, allowed) in [
            (Mode.guide, Sight.text, false, true), (.guide, .vision, true, false),
            (.guide, .off, false, false), (.review, .text, false, false), (.assist, .vision, false, false),
        ] {
            var earlier = EarlierLabels(target: target)
            earlier.append(frame("Repairing"))
            let f = FlightFixture(Array(repeating: #"{"action":"answer","text":"Done"}"#, count: 2))
            f.settings.mode = mode
            f.settings.sight = sight
            if remote { f.settings.destination = "example.invalid" }
            f.mac.labels = "[31,25] Complete"
            f.runner.submit("What changed?", settings: f.settings, earlier: earlier)
            if remote { f.runner.approve(try await f.approval()) }
            #expect(try await f.next() == .done("Done"))
            #expect(f.model.requests.first?.prompt.contains("Repairing") == allowed)
            #expect(!f.runner.history.joined().contains("Repairing"))
            #expect(try await f.next("And now?") == .done("Done"))
            #expect(f.model.requests.last?.prompt.contains("Repairing") == false)
            #expect(f.mac.actions.isEmpty)
        }
    }
}
