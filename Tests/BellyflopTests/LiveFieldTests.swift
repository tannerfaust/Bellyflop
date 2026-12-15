import AVFoundation
import AppKit
import FieldSupport
import Flight
import Testing

@testable import Bellyflop

/// Optional field test. It is locally scoped, never requests access and never
/// logs, sends or persists a recording, transcript, frame or model answer.
@MainActor @Suite(.serialized) struct LiveFieldTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["BELLYFLOP_TEST_EDIT"] == "1"))
    func reviewsSpeechThenTypesIntoThePad() async throws {
        try #require(AVCaptureDevice.authorizationStatus(for: .audio) == .authorized)
        let path = try #require(ProcessInfo.processInfo.environment["BELLYFLOP_PAD"])
        try await FieldRoutine.run(
            padURL: URL(fileURLWithPath: path, isDirectory: true),
            voiceCheck: { target in
                let app = AppModel(preview: true)
                app.preferences.mode = .review
                app.preferences.liveEngine = .local
                let output = AVSpeechSynthesizer()
                defer {
                    app.stop()
                    output.stopSpeaking(at: .immediate)
                }
                try #require(app.currentTarget() == target)
                app.toggleLive()
                app.confirmLive()
                let live = try #require(app.live)
                let handle = live.onStep
                var exact = false
                live.onStep = { action, spoken, jpeg in
                    guard case .type(let string) = action, string.lowercased() == "hello",
                        spoken.lowercased().contains("hello")
                    else { return }
                    exact = true
                    handle(action, spoken, jpeg)
                }
                for _ in 0..<600 {
                    if live.listening || live.stopped { break }
                    try await Task.sleep(for: .milliseconds(100))
                }
                try #require(live.listening, "Check device grants. \(app.voiceIssue)")
                let message = AVSpeechUtterance(string: "Type the word hello.")
                message.voice = AVSpeechSynthesisVoice(language: "en-US")
                output.speak(message)
                for _ in 0..<220 {
                    if case .approval = app.phase { break }
                    if live.stopped { break }
                    try await Task.sleep(for: .milliseconds(80))
                }
                try #require(exact)
                try #require(app.live === live && app.currentTarget() == target)
                guard case .approval(let request) = app.phase, request.kind == .action,
                    request.detail.lowercased() == "type “hello”"
                else {
                    Issue.record("Exact test approval missing.")
                    return
                }
                // Only this literal test word, only the frontmost disposable field.
                try Task.checkCancellation()
                app.runner.approve(request)
                for _ in 0..<60 {
                    if !app.phase.active { break }
                    try await Task.sleep(for: .milliseconds(80))
                }
                #expect(app.phase == .done("Typed the requested text."))
            })
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["BELLYFLOP_TEST_AV"] == "1"))
    func noticesRealChangeWhileStartingWithoutAudio() async throws {
        let path = try #require(ProcessInfo.processInfo.environment["BELLYFLOP_PAD"])
        try await FieldRoutine.run(
            padURL: URL(fileURLWithPath: path, isDirectory: true), controls: false,
            liveCheck: { target, show83 in
                let app = AppModel(preview: true)
                app.preferences.mode = .guide
                app.preferences.liveEngine = .local
                app.preferences.liveWatch = true
                defer { app.stop() }
                try #require(app.currentTarget() == target)
                app.toggleLive()
                app.confirmLive(startMuted: true)
                let live = try #require(app.live)
                for _ in 0..<600 {
                    if live.listening || live.stopped { break }
                    try await Task.sleep(for: .milliseconds(100))
                }
                try #require(live.listening && live.muted, "\(app.voiceIssue)")
                try await Task.sleep(for: .seconds(1))
                try await show83()
                for _ in 0..<200 {
                    if !live.reply.isEmpty || live.stopped { break }
                    try await Task.sleep(for: .milliseconds(100))
                }
                let noticed = live.reply.contains("83") && live.frames >= 2
                print("Live hardware · automatic change noticed \(noticed), started muted \(live.muted)")
                #expect(noticed)
                #expect(live.heard.isEmpty && live.level == 0 && live.muted && !live.stopped)
            })
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["BELLYFLOP_TEST_AV"] == "1"))
    func hearsSpeechAsTheRealScreenChanges() async throws {
        try #require(AVCaptureDevice.authorizationStatus(for: .audio) == .authorized)
        let path = try #require(ProcessInfo.processInfo.environment["BELLYFLOP_PAD"])
        let pad = URL(fileURLWithPath: path, isDirectory: true)
        try await FieldRoutine.run(
            padURL: pad, controls: false,
            liveCheck: { target, show83 in
                let app = AppModel(preview: true)
                app.preferences.mode = .guide
                app.preferences.liveEngine = .local
                let output = AVSpeechSynthesizer()
                defer {
                    app.stop()
                    output.stopSpeaking(at: .immediate)
                }
                try #require(app.currentTarget() == target)
                app.toggleLive()
                try #require(app.confirmingLive)
                app.confirmLive()
                let live = try #require(app.live)
                for _ in 0..<600 {
                    if live.listening || live.stopped { break }
                    try await Task.sleep(for: .milliseconds(100))
                }
                try #require(live.listening, "Check device grants. \(app.voiceIssue)")
                let message = AVSpeechUtterance(
                    string:
                        "Please look at the screen while it changes. Read just the number inside the button that you see now. Please answer with the current number only."
                )
                message.voice = AVSpeechSynthesisVoice(language: "en-US")
                message.rate = 0.46
                output.speak(message)
                let start = ContinuousClock.now
                var changed = false
                var early = false
                var level = 0.0
                while start.duration(to: .now) < .seconds(25), !live.stopped {
                    try await Task.sleep(for: .milliseconds(70))
                    level = max(level, live.level)
                    if start.duration(to: .now) >= .seconds(2), !changed {
                        try await show83()
                        changed = true
                    }
                    if output.isSpeaking && live.previewCount > 0 { early = true }
                    if !output.isSpeaking && live.finalCount > 0 && !live.working { break }
                }
                let correct = live.reply.contains("83")
                let asked = live.heard.localizedCaseInsensitiveContains("number")
                print(
                    "Live hardware · frames \(live.frames), early \(early), previews \(live.previewCount), finals \(live.finalCount), audible \(level > 0.27), heard question \(asked), latest value correct \(correct)"
                )
                #expect(!live.stopped, "\(app.voiceIssue)")
                #expect(live.frames >= 2)
                #expect(level > 0.27)
                #expect(asked)
                #expect(early)
                #expect(correct)
                app.toggleVoice()
                try #require(live.muted && live.listening && live.level == 0)
                let previous = live.finalCount
                app.draft = "Read only the current number inside the button."
                app.submitDraft()
                for _ in 0..<140 {
                    if live.finalCount > previous || live.stopped { break }
                    try await Task.sleep(for: .milliseconds(100))
                }
                let typedSucceeded = live.finalCount == previous + 1 && live.reply.contains("83")
                #expect(typedSucceeded)
                #expect(live.level == 0 && live.muted)
                app.toggleVoice()
                for _ in 0..<40 {
                    if live.status == "Listening" || live.stopped { break }
                    try await Task.sleep(for: .milliseconds(80))
                }
                #expect(!live.muted && live.status == "Listening")
                print(
                    "Live hardware · typed while muted \(typedSucceeded), microphone resumed \(!live.muted && live.status == "Listening")"
                )
                app.escape()
                app.escape()
                #expect(live.stopped)
                #expect(!live.listening)
                #expect(app.live == nil)
            })
    }
}
