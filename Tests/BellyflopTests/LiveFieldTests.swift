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

/// Compare a completed turn to the script, independently of the pad renderer.
/// Keep private speech and model output out of Swift Testing failures.
enum FieldEvidence {
    case afterSpeech, whileMuted

    func matches(_ text: String, finals: Int, answered: Bool, working: Bool) -> Bool {
        guard answered, !working, finals == (self == .afterSpeech ? 1 : 2) else { return false }
        let number = self == .afterSpeech ? "83" : "27"
        let reply = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return reply == number || reply == number + "."
    }

    static func identifiedChange(_ text: String) -> Bool {
        guard text.split(whereSeparator: { !$0.isNumber }) == ["61", "83"] else { return false }
        let words = text.lowercased().replacingOccurrences(of: "→", with: " to ")
            .split { $0.isWhitespace || $0.isPunctuation }
        guard !text.contains("?"), words.allSatisfy({ !["no", "not", "never", "or"].contains($0) })
        else { return false }
        let phrase = words.joined(separator: " ")
        return phrase.contains("61 to 83") || phrase.contains("61 changed to 83")
            || phrase.contains("61 became 83")
    }

    static func canReview(_ action: Action, heard: String) -> Bool {
        guard case .type("hello") = action else { return false }
        let words = heard.lowercased().split { $0.isWhitespace || $0.isPunctuation }
        return words == ["type", "the", "word", "hello"]
    }
}

/// Optional field test. It is locally scoped, never requests access and never
/// logs, sends or persists a recording, transcript, frame or model answer.
@MainActor @Suite(.serialized) struct LiveFieldTests {
    private static let batch = FieldBatch()

    private enum Failure: Error { case missingApproval, missingPadOptIn, missingEditor }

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

    // Distinct opt-in. Never turn on the microphone or speaker tests when
    // asking for a file replay. Only the literal fixture can reach the pad.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["BELLYFLOP_SILENT_PAD"] == "1"))
    func silentFileToPad() async throws {
        try await run { pad in
            let heard = try await FileSpeech.decode("Type the word hello.")
            try #require(FieldEvidence.canReview(.type("hello"), heard: heard))
            try await FieldRoutine.run(
                padURL: pad,
                voiceCheck: { target in
                    let app = AppModel(preview: true)
                    app.preferences.voiceEngine = .whisper
                    app.preferences.mode = .review
                    defer { app.stop() }
                    guard let field = focusedEditor(in: target.pid), app.currentTarget() == target else {
                        throw Failure.missingEditor
                    }
                    app.onVoice(.speechBegan)
                    app.onVoice(.final(heard))
                    for _ in 0..<60 {
                        if case .approval = app.phase { break }
                        if !app.phase.active { break }
                        try await Task.sleep(for: .milliseconds(50))
                    }
                    guard case .approval(let request) = app.phase, request.kind == .action,
                        request.detail == "Type “hello”", request.displayID == target.displayID,
                        app.runner.calls == 0
                    else { throw Failure.missingApproval }
                    var text: CFTypeRef?
                    guard focusedEditor(in: target.pid) == field,
                        AXUIElementCopyAttributeValue(field, kAXValueAttribute as CFString, &text) == .success,
                        text as? String == "", app.currentTarget() == target
                    else { throw Failure.missingEditor }
                    try Task.checkCancellation()
                    app.runner.approve(request)
                    for _ in 0..<60 {
                        if !app.phase.active { break }
                        try await Task.sleep(for: .milliseconds(50))
                    }
                    try #require(app.phase == .done("Typed the requested text."))
                    print("Whisper file replay · exact approved edit, no audio devices")
                })
        }
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["BELLYFLOP_TEST_EDIT"] == "1"))
    func reviewsSpeechThenTypesIntoThePad() async throws {
        try await run(spokenEdit)
    }

    private func awaitStartup(_ live: LiveSession) async throws {
        // Asset verification, model startup, first frame and first microphone
        // packet are sequential. The model alone has a 60 second deadline.
        let deadline = ContinuousClock.now + .seconds(90)
        while !live.listening && !live.stopped && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(100))
        }
    }

    /// The disposable pad owns one editable field. A PID match alone does
    /// not tell us whether that same field still has keyboard focus.
    private func focusedEditor(in pid: pid_t) -> AXUIElement? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.15)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &value) == .success,
            let value, CFGetTypeID(value) == AXUIElementGetTypeID()
        else { return nil }
        let field = value as! AXUIElement
        AXUIElementSetMessagingTimeout(field, 0.15)
        var owner: pid_t = 0
        var role: CFTypeRef?
        guard AXUIElementGetPid(field, &owner) == .success, owner == pid,
            AXUIElementCopyAttributeValue(field, kAXRoleAttribute as CFString, &role) == .success,
            role as? String == kAXTextFieldRole
        else { return nil }
        return field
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
                guard let editor = focusedEditor(in: target.pid) else { throw Failure.missingEditor }
                app.toggleLive()
                app.confirmLive()
                let live = try #require(app.live)
                let handle = live.onStep
                var exact = false
                live.onStep = { action, spoken, jpeg in
                    guard !exact, FieldEvidence.canReview(action, heard: spoken) else { return }
                    exact = true
                    handle(action, spoken, jpeg)
                }
                try await awaitStartup(live)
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
                    request.detail == "Type “hello”"
                else {
                    throw Failure.missingApproval
                }
                // Only this literal test word, only the frontmost disposable field.
                guard focusedEditor(in: target.pid) == editor, app.currentTarget() == target else {
                    throw Failure.missingEditor
                }
                try Task.checkCancellation()
                app.runner.approve(request)
                for _ in 0..<60 {
                    if !app.phase.active { break }
                    try await Task.sleep(for: .milliseconds(80))
                }
                try #require(app.phase == .done("Typed the requested text."))
            })
    }

    @Test(
        .enabled(
            if: ProcessInfo.processInfo.environment["BELLYFLOP_TEST_AV"] == "1"
                || ProcessInfo.processInfo.environment["BELLYFLOP_SILENT_PAD"] == "1"))
    func noticesRealChangeWhileStartingWithoutAudio() async throws {
        try await run(silentChange)
    }

    private func silentChange(pad: URL) async throws {
        try await FieldRoutine.run(
            padURL: pad, controls: false,
            liveCheck: { target, advance in
                let app = AppModel(preview: true)
                app.preferences.mode = .guide
                app.preferences.liveEngine = .local
                app.preferences.liveAudioReplies = false
                app.preferences.liveWatch = true
                defer { app.stop() }
                try #require(app.currentTarget() == target)
                app.toggleLive()
                app.confirmLive(startMuted: true)
                let live = try #require(app.live)
                try await awaitStartup(live)
                try #require(live.listening && live.muted, "\(app.voiceIssue)")
                try await Task.sleep(for: .seconds(1))
                let before = live.frames
                try await advance()
                for _ in 0..<200 {
                    if !live.reply.isEmpty || live.stopped { break }
                    try await Task.sleep(for: .milliseconds(100))
                }
                let noticed = live.frames > before && FieldEvidence.identifiedChange(live.reply)
                print("Live hardware · automatic change noticed \(noticed), started muted \(live.muted)")
                if !noticed {
                    // Log only fixture matches. Never log a captured frame or its description.
                    let values = live.reply.split(whereSeparator: { !$0.isNumber })
                    print(
                        "Change check · new frame \(live.frames > before) · answer \(!live.reply.isEmpty) · stopped \(live.stopped)"
                    )
                    print(
                        "Change check · earlier \(values.contains("61")) · current \(values.contains("83")) · ordered \(values == ["61", "83"])"
                    )
                }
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
            liveCheck: { target, advance in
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
                try await awaitStartup(live)
                try #require(live.listening, "Check device grants. \(app.voiceIssue)")
                let message = AVSpeechUtterance(
                    string:
                        "Please look at the screen while it changes. Read just the number inside the button that you see now. Please answer with the current number only."
                )
                message.voice = AVSpeechSynthesisVoice(language: "en-US")
                message.rate = 0.46
                let before = live.frames
                try #require(live.finalCount == 0 && live.previewCount == 0)
                output.speak(message)
                let start = ContinuousClock.now
                var changed = false
                var early = false
                var level = 0.0
                while start.duration(to: .now) < .seconds(25), !live.stopped {
                    try await Task.sleep(for: .milliseconds(70))
                    level = max(level, live.level)
                    if start.duration(to: .now) >= .seconds(2), !changed {
                        try #require(output.isSpeaking)
                        try await advance()
                        changed = true
                    }
                    if output.isSpeaking && live.previewCount > 0 && live.finalCount == 0
                        && !live.heard.isEmpty
                    {
                        early = true
                    }
                    if !output.isSpeaking && live.finalCount > 0 && !live.working { break }
                }
                let correct = FieldEvidence.afterSpeech.matches(
                    live.reply, finals: live.finalCount, answered: live.lastFinalWasAnswer,
                    working: live.working)
                let asked = live.heard.localizedCaseInsensitiveContains("number")
                print(
                    "Live hardware · frames \(live.frames), early \(early), previews \(live.previewCount), finals \(live.finalCount), audible \(level > 0.27), heard question \(asked), latest value correct \(correct)"
                )
                try #require(!live.stopped, "\(app.voiceIssue)")
                try #require(changed && !output.isSpeaking && live.frames > before)
                try #require(level > 0.27)
                try #require(asked)
                try #require(early)
                try #require(correct)
                app.toggleVoice()
                try #require(live.muted && live.listening && live.level == 0)
                // A cached answer to the first question must not satisfy the follow-up.
                let previous = live.finalCount
                let frames = live.frames
                try await advance()
                for _ in 0..<50 {
                    if live.frames > frames || live.stopped { break }
                    try await Task.sleep(for: .milliseconds(100))
                }
                try #require(live.frames > frames && !live.stopped && live.muted)
                try #require(app.live === live && app.currentTarget() == target)
                let question = "Read only the current number inside the button."
                app.draft = question
                app.submitDraft()
                for _ in 0..<140 {
                    if (live.finalCount > previous && !live.working) || live.stopped { break }
                    try await Task.sleep(for: .milliseconds(100))
                }
                let typedSucceeded =
                    !live.stopped && live.heard == question
                    && FieldEvidence.whileMuted.matches(
                        live.reply, finals: live.finalCount, answered: live.lastFinalWasAnswer,
                        working: live.working)
                try #require(typedSucceeded)
                try #require(live.level == 0 && live.muted)
                app.toggleVoice()
                let deadline = ContinuousClock.now + .seconds(6)
                while !live.acceptsVoice && !live.stopped && ContinuousClock.now < deadline {
                    try await Task.sleep(for: .milliseconds(80))
                }
                try #require(live.acceptsVoice)
                print(
                    "Live hardware · typed while muted \(typedSucceeded), microphone resumed \(live.acceptsVoice)"
                )
                app.escape()
                app.escape()
                try #require(live.stopped)
                try #require(!live.listening)
                try #require(app.live == nil)
            })
    }
}
