import AVFoundation
import AppKit
import FieldSupport
import Flight
import Testing

@testable import Bellyflop

/// Swift Testing serializes the tests but would continue after a thrown error.
/// A fresh test process is the only way to retry an interrupted batch.
@MainActor final class FieldBatch {
    struct Stopped: Error, CustomStringConvertible {
        let description = "Field batch stopped. Start a new run to open another pad."
    }

    private var ready = true

    func run(_ check: @MainActor () async throws -> Void) async throws {
        guard ready else { throw Stopped() }
        ready = false
        try Task.checkCancellation()
        try await check()
        try Task.checkCancellation()
        ready = true
    }
}

/// Optional field test. It is locally scoped, never requests access and never
/// logs, sends or persists a recording, transcript, frame or model answer.
@MainActor @Suite(.serialized) struct LiveFieldTests {
    private static let batch = FieldBatch()

    private enum Failure: Error { case missingApproval, missingPadOptIn }

    private func run(_ check: @MainActor (URL) async throws -> Void) async throws {
        try await Self.batch.run {
            // Check explicit opt-in before even querying hardware permissions.
            let environment = ProcessInfo.processInfo.environment
            guard environment["BELLYFLOP_FIELD"] == "1", let path = environment["BELLYFLOP_PAD"],
                !path.isEmpty
            else { throw Failure.missingPadOptIn }
            try await check(URL(fileURLWithPath: path, isDirectory: true))
        }
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["BELLYFLOP_TEST_EDIT"] == "1"))
    func reviewsSpeechThenTypesIntoThePad() async throws {
        try await run(spokenEdit)
    }

    private func spokenEdit(pad: URL) async throws {
        try #require(AVCaptureDevice.authorizationStatus(for: .audio) == .authorized)
        try await FieldRoutine.run(
            padURL: pad,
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
                    throw Failure.missingApproval
                }
                // Only this literal test word, only the frontmost disposable field.
                try Task.checkCancellation()
                app.runner.approve(request)
                for _ in 0..<60 {
                    if !app.phase.active { break }
                    try await Task.sleep(for: .milliseconds(80))
                }
                try #require(app.phase == .done("Typed the requested text."))
            })
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["BELLYFLOP_TEST_AV"] == "1"))
    func noticesRealChangeWhileStartingWithoutAudio() async throws {
        try await run(silentChange)
    }

    private func silentChange(pad: URL) async throws {
        try await FieldRoutine.run(
            padURL: pad, controls: false,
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
                try #require(noticed)
                try #require(live.heard.isEmpty && live.level == 0 && live.muted && !live.stopped)
            })
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["BELLYFLOP_TEST_AV"] == "1"))
    func hearsSpeechAsTheRealScreenChanges() async throws {
        try await run(spokenQuestion)
    }

    private func spokenQuestion(pad: URL) async throws {
        try #require(AVCaptureDevice.authorizationStatus(for: .audio) == .authorized)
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
                try #require(!live.stopped, "\(app.voiceIssue)")
                try #require(live.frames >= 2)
                try #require(level > 0.27)
                try #require(asked)
                try #require(early)
                try #require(correct)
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
                try #require(typedSucceeded)
                try #require(live.level == 0 && live.muted)
                app.toggleVoice()
                for _ in 0..<40 {
                    if live.status == "Listening" || live.stopped { break }
                    try await Task.sleep(for: .milliseconds(80))
                }
                try #require(!live.muted && live.status == "Listening")
                print(
                    "Live hardware · typed while muted \(typedSucceeded), microphone resumed \(!live.muted && live.status == "Listening")"
                )
                app.escape()
                app.escape()
                try #require(live.stopped)
                try #require(!live.listening)
                try #require(app.live == nil)
            })
    }
}
