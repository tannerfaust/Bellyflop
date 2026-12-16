import Flight
import Foundation
import Testing

@testable import Bellyflop
@testable import Voice

/// Replay the ordinary speech path against an in-memory app. No system input,
/// accessibility observer, screen capture, microphone or playback.
@MainActor @Suite(.serialized, .timeLimit(.minutes(2)))
struct SilentWorkflowTests {
    private final class Editor: Computer, Reasoner {
        let target = VoiceTarget(pid: 51, displayID: 6)
        var field = ""
        var find: String?
        var offset = 0
        var opened = ""
        var actions: [Action] = []

        func observe(image: Bool, ocr: Bool) async throws -> Observation {
            #expect(!image && !ocr)
            return Observation(app: "Sample", pid: target.pid, displayID: target.displayID)
        }

        func observeFindField(after scene: Observation) async throws -> Observation {
            guard find == "" else { throw FlightError.message("The Find field did not open.") }
            return scene
        }

        func perform(_ action: Action, on scene: Observation, pace: Pace) async throws {
            #expect(scene.pid == target.pid && scene.displayID == target.displayID)
            switch action {
            case .type(let text):
                if find == nil { field += text } else { find?.append(text) }
            case .key("cmd+f"): find = ""
            case .scroll(let distance, nil): offset += distance
            case .open(let app): opened = app
            default: throw FlightError.message("Unexpected action in the sample editor.")
            }
            actions.append(action)
        }

        func clear() {}
        func predict(_ request: Request) async throws -> Reply {
            throw FlightError.message("Unexpected model request.")
        }
    }

    private func replay(_ phrase: String, expected: [Action]) async throws {
        let app = AppModel(preview: true)
        let editor = Editor()
        app.preferences.voiceEngine = .whisper
        app.currentTarget = { editor.target }
        app.runner = Runner(computer: editor, model: editor)
        defer { app.runner.stop() }
        let stream = AsyncStream.makeStream(of: Phase.self)
        app.runner.onPhase = { phase in
            if case .running = phase { return }
            stream.continuation.yield(phase)
        }
        var events = stream.stream.makeAsyncIterator()
        app.onVoice(.speechBegan)
        app.onVoice(.partial(phrase))
        await Task.yield()
        #expect(editor.actions.isEmpty && app.runner.phase == .idle)
        app.onVoice(.final(phrase))
        for (index, action) in expected.enumerated() {
            switch action {
            case .type, .key:
                guard case .approval(let approval) = await events.next() else {
                    throw FlightError.message("No review of \(action.summary) for \(phrase)")
                }
                try #require(approval.detail == action.summary && approval.title == "Review · Sample")
                #expect(editor.actions.count == index)
                #expect(editor.field.isEmpty && (editor.find ?? "").isEmpty)
                app.runner.approve(approval)
            default: break
            }
        }
        guard case .done = await events.next() else {
            throw FlightError.message("Incomplete request: " + phrase)
        }
        #expect(app.runner.calls == 0)
        #expect(editor.actions == expected)
        switch expected.last {
        case .open: #expect(editor.opened == "Safari")
        case .scroll(let distance, _): #expect(editor.offset == distance)
        case .type(let text):
            if expected.count == 2 {
                #expect(editor.find == text && editor.field.isEmpty)
            } else {
                #expect(editor.field == text && editor.find == nil)
            }
        default: Issue.record("Missing expectation for this example.")
        }
    }

    @Test func recognizedCommandsReachTheIntendedControl() async throws {
        try await replay("Can you open Safari?", expected: [.open("Safari")])
        try await replay("Type the word hello.", expected: [.type("hello")])
        try await replay("Typed Hello World.", expected: [.type("Hello World.")])
        try await replay("Scroll down.", expected: [.scroll(540, at: nil)])
        try await replay("Scroll up.", expected: [.scroll(-540, at: nil)])
        try await replay("Search this page for Coral.", expected: [.key("cmd+f"), .type("Coral")])
    }

    @Test func spokenBrowserDestinationNeverBecomesAnAppOrKeystrokes() async throws {
        let app = AppModel(preview: true)
        let editor = Editor()
        app.preferences.voiceEngine = .whisper
        app.preferences.mode = .assist
        app.preferences.sight = .vision
        app.currentTarget = { editor.target }
        app.runner = Runner(computer: editor, model: editor)
        defer { app.runner.stop() }
        let events = AsyncStream.makeStream(of: Phase.self)
        app.runner.onPhase = { phase in
            if case .running = phase { return }
            events.continuation.yield(phase)
        }
        let phrase = "Open Safari and YouTube there."
        app.onVoice(.speechBegan)
        app.onVoice(.partial("Open Safari"))
        #expect(editor.actions.isEmpty)
        app.onVoice(.final(phrase))
        var stream = events.stream.makeAsyncIterator()
        guard case .approval(let card) = await stream.next() else {
            Issue.record("Expected a website review instead of \(app.runner.phase)")
            return
        }
        #expect(card.detail == "Open https://www.youtube.com/ in Safari")
        #expect(editor.actions.isEmpty && app.runner.calls == 0)
        app.stop()
        app.runner.approve(card)
        #expect(editor.actions.isEmpty)
        #expect(AppModel.finalInstruction(phrase, prefix: "Open Safari", phase: .done("Open Safari")) == phrase)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["BELLYFLOP_SILENT_VOICE"] == "1"))
    func fileOnlyWhisperReplay() async throws {
        let samples: [(String, [Action])] = [
            ("Open Safari.", [.open("Safari")]),
            ("Type the word hello.", [.type("hello")]),
            ("Scroll down.", [.scroll(540, at: nil)]),
            ("Scroll up.", [.scroll(-540, at: nil)]),
            ("Search for coral.", [.key("cmd+f"), .type("Coral")]),
        ]
        for (phrase, expected) in samples {
            let heard = try await FileSpeech.decode(phrase)
            print("File replay · \(phrase) → \(heard)")
            try await replay(heard, expected: expected)
        }
    }
}

enum FileSpeech {
    static func decode(_ phrase: String) async throws -> String {
        let env = ProcessInfo.processInfo.environment
        let executable = URL(fileURLWithPath: try #require(env["BELLYFLOP_WHISPER_CLI"]))
        let weights = URL(fileURLWithPath: try #require(env["BELLYFLOP_WHISPER_MODEL"]))
        let decoder = WhisperCLI(executable: executable, model: weights, language: "auto", bundled: executable)
        let wav = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".wav")
        defer { try? FileManager.default.removeItem(at: wav) }
        let render = Process()
        render.executableURL = URL(fileURLWithPath: "/usr/bin/say")
        render.arguments = [
            "-v", "Samantha", "-o", wav.path, "--file-format=WAVE", "--data-format=LEI16@16000", phrase,
        ]
        try render.run()
        render.waitUntilExit()
        try #require(render.terminationStatus == 0)
        let result = try await decoder.transcribe(Data(contentsOf: wav))
        return try #require(result)
    }
}
