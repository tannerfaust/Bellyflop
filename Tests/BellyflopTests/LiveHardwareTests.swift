import AVFoundation
import Flight
import Foundation
import Testing
import Voice

@testable import Bellyflop

/// Explicit local hardware test. Only uses the existing permission of the test
/// host. Does not request access, save samples or log a microphone transcript.
@MainActor @Suite struct LiveHardwareTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["BELLYFLOP_TEST_MIC"] == "1"))
    func acousticQuestionAndScreen() async throws {
        try #require(AVCaptureDevice.authorizationStatus(for: .audio) == .authorized)
        let model = LocalLive()
        defer { model.stop() }
        try await model.start()
        let pcm = try await AcousticCheck.run()
        let packets = pcm.count / 1920
        print("Microphone delivered \(packets) complete packets of 60 ms.")
        #expect((6...100).contains(packets))
        let card = try AppModel.checkCard()
        let result = try await model.infer(
            .init(turn: 1, stage: .final, pcm: pcm, jpeg: card), guide: true, instructions: "", history: [])
        let heard = result.heard.lowercased()
        let heardQuestion = heard.contains("colo") && heard.contains("button")
        let correctAnswer: Bool
        if case .answer(let response) = result.action {
            correctAnswer = response.lowercased().contains("blue")
        } else {
            correctAnswer = false
        }
        #expect(heardQuestion)
        #expect(correctAnswer)
        print("Acoustic question matched \(heardQuestion), screen answer matched \(correctAnswer).")
    }
}
