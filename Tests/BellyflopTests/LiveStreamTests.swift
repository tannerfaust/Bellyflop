import Flight
import Foundation
import Testing

@testable import Bellyflop

@MainActor @Suite struct LiveStreamTests {
    private let packet = Data(repeating: 5, count: 1920)
    private let quiet = Data(count: 1920)
    private let blue = Data([1, 2, 3])
    private let red = Data([4, 5, 6])

    @Test func idleAudioIsBoundedAndHasNoAuthority() {
        var windows = LiveWindows()
        for _ in 0..<60 { #expect(windows.append(packet, level: 1) == nil) }
        windows.frame(blue)
        for _ in 0..<100 { #expect(windows.append(quiet, level: 0) == nil) }
        #expect(windows.append(packet, level: .nan) == nil)
        #expect(windows.append(Data(), level: 1) == nil)
        #expect(windows.append(packet, level: 0.75) == nil)
        #expect(!windows.speaking)
        #expect(windows.append(packet, level: 0.75) == nil)
        #expect(windows.speaking)
        windows.frame(red)
        var inputs = [LiveWindow]()
        for _ in 0..<45 { if let window = windows.append(packet, level: 0.52) { inputs.append(window) } }
        for _ in 0..<20 { if let window = windows.append(quiet, level: 0) { inputs.append(window) } }
        #expect(inputs.map(\.stage) == [.preview, .preview, .final])
        #expect(inputs.first?.pcm.count == 22 * 1920)
        #expect(inputs.first?.pcm.prefix(4 * 1920) == Data(count: 4 * 1920))
        #expect(inputs.last?.pcm.count == 61 * 1920)
        #expect(inputs.allSatisfy { $0.jpeg == red && $0.earlier == blue })
        #expect(!windows.speaking)
    }

    @Test func maxAudioWindowRollsOver() {
        var windows = LiveWindows()
        windows.frame(blue)
        var finals = 0
        for _ in 0..<1200 {
            if let window = windows.append(packet, level: 0.75) {
                #expect(window.pcm.count <= 24 * 32_000)
                if window.stage == .final { finals += 1 }
            }
        }
        #expect(finals == 3)
    }

    @Test func mutePurgesLeadAndIncompleteAudio() throws {
        var windows = LiveWindows()
        windows.frame(blue)
        for _ in 0..<8 { _ = windows.append(packet, level: 0.8) }
        let spoken = windows.turn
        windows.discardSpeech()
        #expect(windows.turn != spoken)
        for _ in 0..<20 { #expect(windows.append(quiet, level: 0) == nil) }
        let request = windows.type("Where?")
        let typed = try #require(request)
        #expect(typed.stage == .typed && typed.pcm.isEmpty && typed.jpeg == blue)
        #expect(typed.earlier == nil)
    }

    @Test func requestUsesOriginalWaveformAndCurrentAndEarlierImages() throws {
        let window = LiveWindow(turn: 2, stage: .preview, pcm: packet, jpeg: red, earlier: blue)
        let data = try LivePrompt.request(window, guide: true, instructions: "", history: [])
        let text = String(decoding: data, as: UTF8.self)
        let wave = LivePrompt.wav(packet)
        #expect(wave.prefix(4) == Data("RIFF".utf8))
        #expect(wave.count == packet.count + 44)
        #expect(wave.suffix(packet.count) == packet)
        #expect(text.contains(wave.base64EncodedString()))
        #expect(text.contains("image/jpeg;base64," + blue.base64EncodedString()))
        #expect(text.contains("image/jpeg;base64," + red.base64EncodedString()))
        #expect(!text.contains(#""click""#))
        let typed = LiveWindow(turn: 3, stage: .typed, pcm: Data(), jpeg: red, text: "A question")
        let message = try LivePrompt.request(typed, guide: false, instructions: "", history: [])
        #expect(!String(decoding: message, as: UTF8.self).contains("input_audio"))
    }

    @Test func malformedOrTruncatedRepliesCannotProposeInput() throws {
        let window = LiveWindow(turn: 3, stage: .final, pcm: packet, jpeg: red)
        func bytes(_ object: String, reason: String = "stop") throws -> Data {
            try JSONSerialization.data(withJSONObject: [
                "choices": [["finish_reason": reason, "message": ["content": object]] as [String: Any]]
            ])
        }
        for raw in [
            #"{"heard":"hey","step":{"action":"click","x":1020,"y":15}}"#,
            #"{"heard":"test","step":{"action":"shell","text":"ls"}}"#,
            #"{"heard":"test","step":{"action":"type","text":"A\nB"}}"#,
        ] {
            #expect(throws: (any Error).self) { try LivePrompt.decode(bytes(raw), window: window) }
        }
        let valid = #"{"heard":"open","step":{"action":"open","text":"Notes"}}"#
        #expect(throws: (any Error).self) {
            try LivePrompt.decode(bytes(valid, reason: "length"), window: window)
        }
        let silent = try LivePrompt.decode(
            bytes(#"{"heard":"","step":{"action":"open","text":"Notes"}}"#), window: window)
        #expect(silent.action == nil)
    }

    private func eventually(_ ready: () -> Bool) async throws {
        let limit = ContinuousClock.now + .seconds(3)
        while !ready(), ContinuousClock.now < limit { try await Task.sleep(for: .milliseconds(2)) }
        try #require(ready())
    }

    @Test func redirectAndStopDiscardStaleWorkEvenIfProviderIgnoresCancellation() async throws {
        var continuations = [CheckedContinuation<Void, Never>]()
        var results = [String]()
        let stream = LocalStream { request, _ in
            await withCheckedContinuation { continuations.append($0) }
            return LiveResult(heard: request.text, action: .answer(request.text))
        }
        defer {
            stream.stop()
            for continuation in continuations { continuation.resume() }
        }
        stream.onResult = { _, r in results.append(r.heard) }
        stream.frame(blue)
        stream.type("one")
        try await eventually { continuations.count == 1 }
        stream.type("two")
        try await eventually { continuations.count == 2 }
        continuations.removeFirst().resume()
        continuations.removeFirst().resume()
        try await eventually { !results.isEmpty }
        #expect(results == ["two"])
        stream.type("three")
        try await eventually { continuations.count == 1 }
        stream.stop()
        continuations.removeFirst().resume()
        await Task.yield()
        #expect(results == ["two"])
    }

    @Test func silentGuideRequiresAChangeAndRateLimitsIt() async throws {
        var changes = [LiveWindow]()
        let stream = LocalStream { window, _ in
            changes.append(window)
            return LiveResult(heard: "", action: nil)
        }
        let start = ContinuousClock.now
        stream.frame(blue)
        stream.noticeChanges(at: start)
        stream.noticeChanges(at: start + .seconds(6))
        #expect(changes.isEmpty)
        stream.frame(red)
        stream.noticeChanges(at: start + .seconds(7))
        try await eventually { !changes.isEmpty }
        #expect(changes.count == 1)
        #expect(changes.first?.earlier == blue && changes.first?.jpeg == red)
        #expect(changes.first?.stage == .change)
        stream.frame(blue)
        stream.noticeChanges(at: start + .seconds(10))
        await Task.yield()
        #expect(changes.count == 1)
        stream.stop()
    }

    @Test func consentIsRequiredEvenWhenRegularVisionIsEnabled() throws {
        let app = AppModel(preview: true)
        app.preferences.sight = .vision
        app.preferences.liveEngine = .google
        app.toggleLive()
        #expect(app.confirmingLive && app.live == nil)
        app.draft = "open Notes"
        app.submitDraft()
        #expect(app.phase == .idle && app.live == nil)
        app.escape()
        app.escape()
        #expect(!app.confirmingLive && app.live == nil)
        #expect(LiveSession.stopPhrase("Stop listening!"))
        #expect(!LiveSession.stopPhrase("Where is stop?"))
    }

    @Test func cannotStartLocalCaptureDuringRepair() {
        let app = AppModel(preview: true)
        app.preferences.liveEngine = .local
        app.liveInstalled = true
        var page: Page?
        app.openSettings = { page = $0 }
        app.liveDownload = Task {}
        app.toggleLive()
        #expect(page == .live && app.live == nil && !app.confirmingLive)
        app.liveDownload = nil
        app.toggleLive()
        #expect(app.confirmingLive)
        app.stop()
    }

    @Test func initiallyMutedSessionDoesNotOpenInputDuringSetup() {
        let session = LiveSession(target: .init(pid: 0, displayID: 0), prefs: Preferences(), startMuted: true)
        session.toggleMicrophone()
        #expect(session.muted && !session.listening && session.level == 0)
        session.end()
        session.toggleMicrophone()
        #expect(session.stopped && session.muted)
    }

    @Test func oldPreferencesOpenWithPrivateDefaults() throws {
        let old = try JSONEncoder().encode(Preferences())
        var migrated = try JSONDecoder().decode(Preferences.self, from: old)
        #expect(!migrated.liveWatch && !migrated.liveAudioReplies)
        migrated.liveWatch = true
        #expect(!migrated.liveWatch)
        migrated.mode = .guide
        #expect(migrated.liveWatch)
        migrated.mode = .assist
        #expect(migrated.liveSettings.mode == .review)
        migrated.planner = Route(.openAI)
        #expect(migrated.liveSettings.destination == nil)
        migrated.classifier = Route(.anthropic)
        migrated.useClassifier = true
        #expect(migrated.liveSettings.destination == migrated.classifier.host)
    }
}
