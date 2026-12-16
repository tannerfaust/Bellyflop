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

    @Test(.enabled(if: enabled)) func distinguishesTemporaryAndCurrentDetails() async throws {
        let model = LocalLive()
        defer { model.stop() }
        try await model.start()
        let start = try card("61", .systemBlue)
        let first = try card("83", .systemRed)
        let second = try card("27", .systemRed)
        let other = try card("46", .systemBlue)
        let past = try audio("What number appeared briefly in the middle? Answer with the number only.")
        let now = try audio("What number is on the button right now? Answer with the number only.")
        let beginning = try audio("What number was on the button when I started speaking? Just the number.")
        let transient = try audio("Which number flashed by and disappeared? Say only the number.")
        let color = try audio("What color was the button in the middle? Answer with one color.")
        let word = try audio("What word is on the button now? Only the word please.")
        let go = try card("GO", .systemBlue)
        let up = try card("UP", .systemRed)
        let ok = try card("OK", .systemGreen)
        // Change the middle image with identical speech, then keep all images
        // identical and change only the question. No prior model answers.
        let trials: [(Data, Data, Data, Data, LiveResult.Moment, String)] = [
            (past, start, first, start, .middle, "83"), (past, start, second, start, .middle, "27"),
            (now, start, second, start, .now, "61"), (beginning, other, second, start, .start, "46"),
            (now, other, second, start, .now, "61"), (transient, first, other, first, .middle, "46"),
            (color, go, up, ok, .middle, "red"), (color, up, go, ok, .middle, "blue"),
            (word, go, up, ok, .now, "OK"), (word, go, ok, up, .now, "UP"),
        ]
        for (pcm, earlier, middle, current, moment, expected) in trials {
            let window = LiveWindow(
                turn: 1, stage: .final, pcm: pcm, jpeg: current, earlier: earlier, intermediate: middle)
            let before = ContinuousClock.now
            let result = try await model.infer(window, guide: true, instructions: "", history: [])
            print(
                "Live test timeline · \(result.moment?.rawValue ?? "nil") · expected \(expected) · got \(result.action?.summary ?? "nil") · \(before.duration(to: .now))"
            )
            #expect(!result.heard.isEmpty)
            #expect(result.moment == moment)
            #expect(answered(result.action, expected))
        }
    }

    private func replay(
        _ speech: Data, into stream: LocalStream, timing: LiveReplyTiming? = nil,
        beforePacket: (Int, Bool) -> Void
    ) async throws {
        let size = LiveWindows.packetSize
        let start = ContinuousClock.now
        let padded = speech + Data(count: size * 15)
        for index in 0..<(padded.count / size) {
            try await Task.sleep(until: start + .milliseconds(index * 60), clock: .continuous)
            if timing?.aborted != nil { return }
            let padding = index * size >= speech.count
            beforePacket(index, padding)
            let slice = padded.subdata(in: (index * size)..<((index + 1) * size))
            let rms = slice.withUnsafeBytes { raw in
                let values = raw.bindMemory(to: Int16.self)
                return sqrt(values.reduce(0.0) { $0 + pow(Double($1) / 32768.0, 2) } / Double(values.count))
            }
            let level = min(1, max(0, (20 * log10(max(0.00001, rms)) + 60) / 54))
            timing?.packet(slice, level: level, padded: padding)
            stream.append(slice, level: level)
        }
    }

    @Test(.enabled(if: enabled)) func catchesAChangeBetweenTheStartAndFirstPreview() async throws {
        let model = LocalLive()
        defer { model.stop() }
        try await model.start()
        let original = try card("61", .systemBlue)
        let temporary = try card("83", .systemRed)
        let speech = try audio("What number appeared briefly in the middle? Answer with the number only.")
        var restored = false
        var sawPreview = false
        var finals = [LiveResult]()
        var error = ""
        let stream = LocalStream { window, history in
            if window.stage == .preview {
                #expect(restored && window.intermediate == nil)
                sawPreview = true
            } else if window.stage == .final {
                #expect(window.earlier == original && window.jpeg == original)
                #expect(window.intermediate == temporary)
            }
            return try await model.infer(window, guide: true, instructions: "", history: history)
        }
        defer { stream.stop() }
        stream.onResult = { window, result in
            if window.stage == .final { finals.append(result) }
        }
        stream.onError = { error = $0 }
        stream.frame(original)
        try await replay(speech, into: stream) { index, _ in
            if index == 8 { stream.frame(temporary) }
            if index == 16 {
                stream.frame(original)
                restored = true
            }
        }
        for _ in 0..<180 where finals.isEmpty && error.isEmpty {
            try await Task.sleep(for: .milliseconds(100))
        }
        #expect(sawPreview && error.isEmpty && finals.count == 1)
        let final = try #require(finals.first)
        #expect(final.moment == .middle && answered(final.action, "83"))
    }

    @Test(.enabled(if: enabled)) func updatesDuringOngoingSpeech() async throws {
        let model = LocalLive()
        defer { model.stop() }
        try await model.start()
        let blue = try card("61", .systemBlue)
        let red = try card("83", .systemRed)
        let speech = try audio(
            "Please look at the screen while it changes. Read just the number inside the button that you see now. Please answer with the current number only."
        )
        let timing = LiveReplyTiming()
        var finalCorrect: Bool?
        let stream = LocalStream { window, history in
            if window.stage == .preview { #expect(timing.padding == nil) }
            if window.stage == .final {
                let expectedFrames = window.earlier == blue && window.jpeg == red
                #expect(expectedFrames)
            }
            return try await timing.measure(window) {
                try await model.infer(window, guide: true, instructions: "", history: history)
            }
        }
        // Observe the value used by LiveStrip after the real local binding updates it.
        // The sample starts no devices. Never forward a control proposal to the session.
        let session = LiveSession.sample(localStream: stream)
        defer { session.end() }
        let publish = stream.onResult
        stream.onResult = { window, result in
            switch result.action {
            case .answer, .ask, .none: publish(window, result)
            default: return timing.abort()
            }
            if session.stopped { return timing.abort() }
            timing.published(
                window.stage, text: session.reply, answer: result.isAnswer,
                current: timing.changed != nil && window.jpeg == red)
            if window.stage == .final { finalCorrect = answered(result.action, "83") }
        }
        stream.onError = { _ in timing.abort() }
        stream.frame(blue)
        try await replay(speech, into: stream, timing: timing) { index, _ in
            if index == 33 {
                stream.frame(red)
                timing.screenChanged()
            }
        }
        for _ in 0..<180 {
            if finalCorrect != nil || timing.aborted != nil { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        // A final can finish before the cancelled preview actually returns.
        stream.stop()
        for _ in 0..<100 where timing.active > 0 { try await Task.sleep(for: .milliseconds(10)) }
        timing.report()
        #expect(timing.aborted == nil && finalCorrect == true)
        #expect(timing.previews > 0 && timing.correctWhileSpeaking)
        #expect(timing.rollbacks == 0 && timing.active == 0)
    }

    @Test(.enabled(if: enabled)) func everydayLocalControlProposals() async throws {
        let model = LocalLive()
        defer { model.stop() }
        try await model.start()
        let image = try card("61", .systemBlue)
        let phrases = [
            "Open Safari.", "Scroll down.", "Scroll up.", "Press Command F.", "Type the word hello.",
        ]
        for phrase in phrases {
            let sound = try audio(phrase)
            let window = LiveWindow(turn: 1, stage: .final, pcm: sound, jpeg: image)
            let result: LiveResult
            do { result = try await model.infer(window, guide: false, instructions: "", history: []) } catch {
                Issue.record("Failed to decode control for \(phrase)")
                continue
            }
            print("Local control · \(result.heard) · \(result.action?.summary ?? "ignored")")
            #expect(!result.heard.isEmpty)
            switch (phrase, result.action) {
            case ("Open Safari.", .open(let name)): #expect(name.lowercased() == "safari")
            case ("Scroll down.", .scroll(let dy, _)): #expect(dy > 0)
            case ("Scroll up.", .scroll(let dy, _)): #expect(dy < 0)
            case ("Press Command F.", .key(let key)): #expect(key.lowercased() == "cmd+f")
            case ("Type the word hello.", .type(let text)): #expect(text == "hello")
            default: Issue.record("Missing or incorrect Live proposal for \(phrase)")
            }
        }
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
