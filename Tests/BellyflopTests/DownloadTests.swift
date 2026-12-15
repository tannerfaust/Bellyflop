import Foundation
import Testing

@testable import Bellyflop

@MainActor @Suite struct DownloadTests {
    @Test func oneDownloadSurvivesNavigation() async throws {
        let app = AppModel(preview: true)
        app.speechInstalled = false
        app.page = .control
        app.installSpeech(using: { try await Task.sleep(for: .seconds(5)) })
        let first = try #require(app.speechDownload)
        app.page = .start
        app.page = .control
        app.installSpeech(using: { Issue.record("unexpected second download") })
        #expect(app.speechDownload == first)
        app.cancelInstall()
        await first.value
        #expect(!app.speechInstalled && app.speechDownload == nil && app.speechInstallIssue.isEmpty)
        app.installSpeech(using: {})
        await app.speechDownload?.value
        #expect(app.speechInstalled && app.speechDownload == nil)
    }
}
