import AppKit
import Carbon.HIToolbox
import Flight
import Foundation
import Testing

@testable import Bellyflop

@MainActor @Suite struct AppTests {
    @Test func shortcutsPreserveNonLatinTypingAndRespectLatinRemapping() {
        let d = UInt16(kVK_ANSI_D)
        #expect(BarShortcut.resolve(d, "В", [.command, .shift]) == .live)
        #expect(BarShortcut.resolve(d, "в", [.command, .capsLock]) == .voice)
        #expect(BarShortcut.resolve(d, "в", []) == nil)
        #expect(BarShortcut.resolve(d, "D", [.command, .option, .shift]) == nil)
        #expect(BarShortcut.resolve(d, "D", [.command, .control]) == nil)
        #expect(BarShortcut.resolve(d, "e", .command) == nil)
        #expect(BarShortcut.resolve(UInt16(kVK_ANSI_E), "D", [.command, .shift]) == .live)
        #expect(BarShortcut.resolve(UInt16(kVK_ANSI_W), "ц", .command) == .close)
        #expect(BarShortcut.resolve(UInt16(kVK_ANSI_Comma), "б", .command) == .settings)
    }

    @Test func settingsNeverStoreInvalidCredentials() throws {
        var prefs = Preferences()
        prefs.planner = Route(.compatible)
        prefs.classifier = Route(.compatible)
        prefs.planner.url = "https://example.invalid/v1?key=secret"
        prefs.classifier.url = "https://name:secret@example.invalid/v1"
        let encoded = try JSONEncoder().encode(prefs.persistable)
        #expect(!String(decoding: encoded, as: UTF8.self).contains("secret"))
        prefs.classifier.url = "http://127.0.0.1:1123/v1"
        #expect(prefs.persistable.classifier == prefs.classifier)
    }
    @Test func reviewerAndPlannerHaveSeparateConsent() {
        var prefs = Preferences()
        #expect(prefs.settings.destination == nil)
        prefs.classifier = Route(.anthropic)
        #expect(prefs.settings.destination == nil)
        #expect(prefs.settings.classifierSharing == .local)
        prefs.useClassifier = true
        #expect(prefs.settings.destination == nil)
        #expect(prefs.settings.classifierSharing == .remote("api.anthropic.com"))
        prefs.planner = Route(.openAI)
        #expect(prefs.settings.destination == "api.openai.com")
        #expect(prefs.settings.classifierSharing == .remote("api.anthropic.com"))
        #expect(Set(prefs.destinations) == ["api.openai.com", "api.anthropic.com"])
    }
    @Test func partialSpeechNeverEdits() {
        for sample in [
            "type my words", "press Return", "click share", "point to Save", "open Terminal", "scroll down",
        ] {
            #expect(!AppModel.canStartEarly(sample))
        }
        #expect(AppModel.canStartEarly("Open Notes"))
        let phrase = "Open Notes and write a title"
        for phase in [
            Phase.idle, .running("Starting"), .paused, .failed("Failed"),
            .approval(Approval("Allow", "Open Notes")),
        ] {
            #expect(AppModel.finalInstruction(phrase, prefix: "Open Notes", phase: phase) == phrase)
        }
        #expect(
            AppModel.finalInstruction(phrase, prefix: "Open Notes", phase: .done("Open Notes"))
                == "write a title")
    }
    @Test func visionPracticeLocatesControlsFromPixels() async throws {
        let sim = Practice()
        let scene = try await sim.observe(image: true, ocr: true)
        let labels = LabelMap(scene.text)
        #expect(scene.jpeg != nil)
        for label in ["Coral", "Apply"] {
            let point = try #require(labels.matches(label, exact: true).first?.center, "OCR: \(scene.text)")
            try await sim.perform(.click(point, count: 1, right: false), on: scene, pace: .fast)
        }
        let result = try await sim.observe(image: true, ocr: true)
        #expect(result.text.contains("Applied Coral"))
    }
    @Test func rehearsalCannotTouchDesktop() async throws {
        let sim = Practice()
        let scene = try await sim.observe(image: false, ocr: true)
        #expect(scene.text.contains("Coral"))
        #expect(scene.jpeg == nil)
        for a in [Action.type("data"), .key("cmd+q"), .open("Notes"), .drag(Point(2, 2), Point(4, 4))] {
            await #expect(throws: FlightError.self) { try await sim.perform(a, on: scene, pace: .fast) }
        }
        try await sim.perform(.click(Point(500, 435), count: 1, right: false), on: scene, pace: .fast)
        #expect(sim.selection?.name == "Coral")
        #expect(sim.applied == nil)
        try await sim.perform(.click(Point(500, 805), count: 1, right: false), on: scene, pace: .fast)
        #expect(sim.title == "Applied Coral")
        sim.reset()
        #expect(sim.selection == nil)
    }
}

@Suite @MainActor struct InstallerTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["BELLYFLOP_TEST_INSTALL"] == "1"))
    func installsVerifiedRuntimeInDisposableFolder() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        try await Runtime.installArchive(in: dir)
        let file = dir.appending(path: Runtime.bin.lastPathComponent).appending(path: "ollama")
        #expect(FileManager.default.isExecutableFile(atPath: file.path))
        let process = Process()
        process.executableURL = file
        process.arguments = ["--help"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.environment = ["HOME": dir.path, "OLLAMA_NO_CLOUD": "1"]
        try process.run()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)
    }
}

extension InstallerTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["BELLYFLOP_TEST_INSTALL"] == "1"))
    func verifiesSpeechWeights() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        try await SpeechWeights.install(in: dir)
        let file = dir.appending(path: SpeechWeights.base.lastPathComponent)
        #expect(try file.resourceValues(forKeys: [.fileSizeKey]).fileSize == 147_951_465)
    }
}
