import AppKit
import Desktop
import Flight
import Providers

extension AppModel {
    func toggleLive() {
        if live != nil || confirmingLive {
            stop()
            return
        }
        stop()
        voiceIssue = ""
        if !previewing { liveInstalled = LiveAssets.current.installed }
        if preferences.liveEngine == .local && (!liveInstalled || liveDownload != nil) {
            openSettings(.live)
            return
        }
        if preferences.liveEngine == .google && !previewing && (try? GeminiLiveKeychain.read()) == nil {
            openSettings(.live)
            return
        }
        confirmingLive = true
        focus()
    }

    func confirmLive(startMuted: Bool = false) {
        guard confirmingLive, live == nil else { return }
        confirmingLive = false
        guard let target = currentTarget(), target.pid != getpid() else {
            voiceIssue = "Bring another app forward, then start Live from the bar."
            return
        }
        inference.config = preferences
        let session = LiveSession(target: target, prefs: preferences, startMuted: startMuted)
        session.onEnd = { [weak self, weak session] issue in
            guard let self, let session, self.live === session else { return }
            self.live = nil
            self.runner.stop()
            self.voiceIssue = issue
            self.activityChanged()
        }
        session.onInterrupt = { [weak self, weak session] in
            guard let self, let session, self.live === session else { return }
            self.runner.stop()
        }
        session.onStep = { [weak self, weak session] action, heard, jpeg in
            guard let self, let session, self.live === session else { return }
            self.runner.proposeLive(
                action, heard: heard, target: target, jpeg: jpeg,
                settings: self.preferences.liveSettings, validate: self.desktop.validateLive)
        }
        live = session
        runner.stop()
        activityChanged()
        session.start()
    }

    func installLive(repair: Bool = false) {
        guard liveDownload == nil, live == nil, micCheck == nil, repair || !liveInstalled else { return }
        liveFraction = 0
        liveInstallStatus = "Preparing download…"
        liveDownload = Task { [self] in
            defer { liveDownload = nil }
            do {
                try await LiveAssets.current.install(repair: repair) { label, progress in
                    Task { @MainActor in
                        guard self.liveDownload != nil, progress >= self.liveFraction else { return }
                        self.liveFraction = progress
                        self.liveInstallStatus = label
                    }
                }
                liveInstalled = LiveAssets.current.installed
                liveInstallStatus =
                    liveInstalled ? (repair ? "Gemma verified." : "") : "Couldn’t verify the installation."
            } catch {
                liveInstallStatus = Task.isCancelled ? "Download cancelled." : error.localizedDescription
            }
        }
    }
}
