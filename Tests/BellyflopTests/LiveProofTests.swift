import AVFoundation
import AppKit
import Flight
import Testing

@testable import Bellyflop

/// A real, offline model test. Keep the words and the picture independent.
@MainActor @Suite(.serialized) struct LiveProofTests {
    nonisolated static let enabled = ProcessInfo.processInfo.environment["BELLYFLOP_TEST_LIVE"] == "1"

    private func audio(_ question: String) throws -> Data {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".wav")
        defer { try? FileManager.default.removeItem(at: url) }
        let say = Process()
        say.executableURL = URL(fileURLWithPath: "/usr/bin/say")
        say.arguments = [
            "-v", "Samantha", "-o", url.path, "--file-format=WAVE", "--data-format=LEI16@16000", question,
        ]
        try say.run()
        say.waitUntilExit()
        try #require(say.terminationStatus == 0)
        let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatInt16, interleaved: false)
        let buffer = try #require(
            AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
        try file.read(into: buffer)
        return Data(bytes: try #require(buffer.int16ChannelData)[0], count: Int(buffer.frameLength) * 2)
    }

    private func card(_ n: String, _ color: NSColor) throws -> Data {
        let image = NSImage(size: .init(width: 640, height: 360))
        image.lockFocus()
        NSColor.white.setFill()
        NSRect(x: 0, y: 0, width: 640, height: 360).fill()
        color.setFill()
        NSBezierPath(roundedRect: .init(x: 116, y: 73, width: 408, height: 214), xRadius: 24, yRadius: 24)
            .fill()
        (n as NSString).draw(
            at: .init(x: 242, y: 104),
            withAttributes: [
                .font: NSFont.systemFont(ofSize: 126, weight: .bold), .foregroundColor: NSColor.white,
            ])
        image.unlockFocus()
        let bytes = try #require(image.tiffRepresentation)
        let bmp = try #require(NSBitmapImageRep(data: bytes))
        return try #require(bmp.representation(using: .jpeg, properties: [.compressionFactor: 0.92]))
    }

    /// An answer listing every candidate or a typed action is not evidence.
    private func answered(_ action: Action?, _ expected: String) -> Bool {
        guard case .answer(let text) = action else { return false }
        let reply = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let target = expected.lowercased()
        return reply == target || reply == target + "."
    }

    @Test func scoringRequiresOneAnswer() {
        #expect(answered(.answer("  BLUE.  "), "blue"))
        #expect(!answered(.answer("61 83 blue red"), "83"))
        #expect(!answered(.answer("183"), "83"))
        #expect(!answered(.answer("-83"), "83"))
        #expect(!answered(.answer("83?"), "83"))
        #expect(!answered(.type("83"), "83"))
        #expect(!answered(.ask("83"), "83"))
    }

    @Test(.enabled(if: enabled)) func pairedChangesDependOnTheQuestionAndLatestImage() async throws {
        let model = LocalLive()
        defer { model.stop() }
        try await model.start()
        // Reuse the same PCM within each pair. Reuse the exact same JPEG for
        // two different questions. No labels, answers or prior turns in the prompt.
        let earlier = try card("52", .darkGray)
        let a = try card("27", .systemBlue)
        let b = try card("64", .systemBlue)
        let c = try card("27", .systemRed)
        let d = try card("OX", .systemBlue)
        let e = try card("UP", .systemBlue)
        let number = try audio("What number is on the button now? Answer with the number only.")
        let color = try audio("What color is the button now? Answer with the color only.")
        let word = try audio("What word is on the button now? Answer with that word only.")
        let trials = [
            (number, b, "64"), (word, d, "OX"), (color, a, "blue"),
            (word, e, "UP"), (color, c, "red"), (number, a, "27"),
        ]
        for (id, trial) in trials.enumerated() {
            let (pcm, jpeg, expected) = trial
            let window = LiveWindow(turn: id + 1, stage: .final, pcm: pcm, jpeg: jpeg, earlier: earlier)
            let result = try await model.infer(window, guide: true, instructions: "", history: [])
            print("Live test pair \(id + 1) · expected \(expected) · got \(result.action?.summary ?? "nil")")
            #expect(!result.heard.isEmpty)
            #expect(answered(result.action, expected), "Pair trial \(id + 1) expected \(expected)")
        }
    }

    @Test(.enabled(if: enabled)) func updatesDuringOngoingSpeech() async throws {
        let model = LocalLive()
        defer { model.stop() }
        try await model.start()
        let blue = try card("61", .systemBlue)
        let red = try card("83", .systemRed)
        var speech = try audio(
            "Please look at the screen while it changes. Read just the number inside the button that you see now. Please answer with the current number only."
        )
        speech.append(Data(count: 1920 * 15))
        var starts = 0
        var previews = 0
        var updatesWhileTalking = 0
        var finishedSpeaking = false
        var commit: LiveResult?
        var error = ""
        let stream = LocalStream { window, history in
            starts += 1
            if window.stage == .preview {
                #expect(!finishedSpeaking)
                previews += 1
            }
            if window.stage == .final {
                #expect(window.earlier == blue)
                #expect(window.jpeg == red)
            }
            return try await model.infer(window, guide: true, instructions: "", history: history)
        }
        defer { stream.stop() }
        stream.onResult = { window, result in
            print(
                "Live test stream \(window.stage) · \(window.pcm.count/32) ms input · \(result.action?.summary ?? "no action")"
            )
            if window.stage == .final { commit = result }
            if window.stage == .preview && !finishedSpeaking,
                case .answer(let text) = result.action, !text.isEmpty
            {
                updatesWhileTalking += 1
            }
        }
        stream.onError = { error = $0 }
        stream.frame(blue)
        let start = ContinuousClock.now
        let count = speech.count / 1920
        for index in 0..<count {
            try await Task.sleep(until: start + .milliseconds(index * 60), clock: .continuous)
            if index == 33 { stream.frame(red) }
            let slice = speech.subdata(in: (index * 1920)..<((index + 1) * 1920))
            let rms = slice.withUnsafeBytes { raw in
                let values = raw.bindMemory(to: Int16.self)
                return sqrt(values.reduce(0.0) { $0 + pow(Double($1) / 32768.0, 2) } / Double(values.count))
            }
            finishedSpeaking = index >= count - 15
            stream.append(slice, level: min(1, max(0, (20 * log10(max(0.00001, rms)) + 60) / 54)))
        }
        for _ in 0..<180 {
            if commit != nil || !error.isEmpty { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        print(
            "Live test · \(starts) calls, \(previews) early calls, \(updatesWhileTalking) updates while speaking."
        )
        #expect(error.isEmpty)
        #expect(previews > 0)
        #expect(updatesWhileTalking > 0)
        let answer = try #require(commit)
        #expect(answered(answer.action, "83"))
    }

    @Test(.enabled(if: enabled)) func hearsAndSeesTogether() async throws {
        let model = LocalLive()
        defer { model.stop() }
        try await model.start()
        let blue = try card("61", .systemBlue)
        let red = try card("83", .systemRed)
        let color = try audio("Which color is the button?")
        let number = try audio("Read just the number inside the button.")
        let trials = [(color, blue, "blue"), (number, blue, "61"), (number, red, "83"), (color, red, "red")]
        for (pcm, jpeg, expected) in trials {
            let turn = LiveWindow(turn: 1, stage: .final, pcm: pcm, jpeg: jpeg)
            let before = ContinuousClock.now
            let result = try await model.infer(turn, guide: false, instructions: "", history: [])
            print(
                "Live test \(expected) · \(result.heard) · \(result.action?.summary ?? "nil") · \(before.duration(to:.now))"
            )
            #expect(!result.heard.isEmpty)
            #expect(answered(result.action, expected))
        }
        let notice = LiveWindow(
            turn: 3, stage: .change, pcm: Data(), jpeg: red, earlier: blue,
            text: LivePrompt.compare)
        let change = try await model.infer(notice, guide: true, instructions: "", history: [])
        print("Live test change · \(change.action?.summary ?? "ignored")")
        guard case .answer(let summary) = change.action else {
            Issue.record("Ignored a major change.")
            return
        }
        #expect(FieldEvidence.identifiedChange(summary))
        let voice = try audio("Type the word hello.")
        let command = try await model.infer(
            .init(turn: 2, stage: .final, pcm: voice, jpeg: red), guide: false, instructions: "", history: [])
        print("Live test · \(command.heard) · \(command.action?.summary ?? "nil")")
        guard let action = command.action else {
            Issue.record("Expected a typing proposal")
            return
        }
        #expect(FieldEvidence.canReview(action, heard: command.heard))
    }
}
