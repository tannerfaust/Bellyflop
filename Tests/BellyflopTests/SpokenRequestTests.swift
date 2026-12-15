import Flight
import Foundation
import Testing

@testable import Bellyflop

@MainActor @Suite struct SpokenRequestTests {
    @Test func earlierScreenContextRequiresExplicitLocalGuide() throws {
        var settings = Preferences()
        settings.mode = .guide
        settings.sight = .vision
        #expect(!settings.canSampleSpeech)
        settings.voiceGuide = true
        #expect(settings.canSampleSpeech)
        settings.useClassifier = true
        settings.classifier = Route(.openAI)
        #expect(!settings.canSampleSpeech)
        settings.useClassifier = false
        settings.planner = Route(.ollama)
        #expect(!settings.canSampleSpeech)
        settings.planner = Route()
        settings.sight = .off
        #expect(!settings.canSampleSpeech)
        settings.sight = .text
        settings.mode = .review
        #expect(!settings.canSampleSpeech)
        let stored = try JSONDecoder().decode(
            Preferences.self, from: JSONEncoder().encode(settings.persistable))
        #expect(stored.voiceGuide)
    }

    @Test func changingTheVoiceTargetPreservesDraftWithoutSubmitting() {
        for newTarget in [VoiceTarget(pid: 9, displayID: 6), VoiceTarget(pid: 5, displayID: 8)] {
            let app = AppModel(preview: true)
            app.currentTarget = { VoiceTarget(pid: 5, displayID: 6) }
            app.onVoice(.speechBegan)
            app.currentTarget = { newTarget }
            app.onVoice(.final("Scroll down"))
            #expect(app.phase == .idle && app.lastRequest.isEmpty)
            #expect(app.draft == "Scroll down" && !app.voiceIssue.isEmpty)
            app.onVoice(.speechBegan)
            app.currentTarget = { nil }
            app.onVoice(.final("Scroll up"))
            #expect(app.draft == "Scroll down")
            #expect(app.runner.history.isEmpty)
        }
    }

    @Test func customWhisperWeightsStartWithoutPreviews() throws {
        var settings = Preferences()
        #expect(settings.whisperPreviews)
        settings.speechModel = URL(filePath: "/Models/another.bin")
        #expect(!settings.whisperPreviews)
        settings.whisperPreviews = true
        let copy = try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(settings))
        #expect(copy.whisperPreviews)
    }
}
