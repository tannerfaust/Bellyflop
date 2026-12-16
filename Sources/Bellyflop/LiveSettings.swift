import Accessibility
import Providers
import SwiftUI

struct LiveSettings: View {
    @Bindable var app: AppModel
    @State private var key = ""
    @State private var message = ""
    @State private var stored = false
    @Environment(\.colorScheme) private var scheme
    private var local: Bool { app.preferences.liveEngine == .local }

    var body: some View {
        Heading("Live", "Talk through what’s on your screen. You can keep speaking as it changes.")
            .onAppear { if !app.previewing { app.liveInstalled = LiveAssets.current.installed } }
        Picker("Live model", selection: $app.preferences.liveEngine) {
            ForEach(LiveEngine.allCases, id: \.self) { engine in
                Text(engine.rawValue).tag(engine).disabled(engine == .local && !LiveAssets.supported)
            }
        }.labelsHidden().pickerStyle(.segmented).disabled(app.micCheck != nil)
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 14) {
                Image(systemName: local ? "macbook" : "network").font(.system(size: 21, weight: .medium))
                    .frame(width: 42, height: 42).background(
                        scheme.strong.opacity(0.062), in: RoundedRectangle(cornerRadius: 11))
                VStack(alignment: .leading, spacing: 3) {
                    Text(local ? "Gemma 4 E2B" : "Gemini 4 Live").font(.system(size: 15, weight: .semibold))
                    Text(local ? "Audio + vision   ·   3.4 GB" : "Google AI Studio   ·   API key")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                if local {
                    if let download = app.liveDownload {
                        Button("Cancel") { download.cancel() }
                    } else if app.liveInstalled {
                        Label("Installed", systemImage: "checkmark.circle.fill").foregroundStyle(.secondary)
                        Button("Verify") { app.installLive(repair: true) }
                            .disabled(app.micCheck != nil)
                            .help("Check installed files and download missing or damaged ones")
                    } else {
                        Button("Install") { app.installLive() }.buttonStyle(Primary(compact: true))
                    }
                }
            }
            if local {
                if app.liveDownload != nil {
                    ProgressView(value: app.liveFraction)
                }
                if !app.liveInstallStatus.isEmpty { caption(app.liveInstallStatus) }
                caption(
                    "Runs offline on Apple silicon. Gemma reads changing frames alongside short, overlapping stretches of your voice. No speech service is needed."
                )
            } else {
                HStack {
                    SecureField(stored ? "Replace Gemini API key" : "Gemini API key", text: $key)
                        .textFieldStyle(.roundedBorder).onSubmit(save)
                    Button("Save", action: save).disabled(key.isEmpty)
                    if stored {
                        Button("Forget") {
                            do {
                                try GeminiLiveKeychain.delete()
                                key = ""
                                stored = false
                                message = "Key removed from Keychain."
                            } catch { message = error.localizedDescription }
                        }
                    }
                }.onAppear {
                    if !app.previewing { stored = (try? GeminiLiveKeychain.read()) != nil }
                }.onDisappear { key = "" }
                if !message.isEmpty { caption(message) }
                caption(
                    "After you confirm, Google receives continuous audio, screen frames, typed messages and your instructions. Listening can use quota even during silence. Your key is saved in Keychain."
                )
                Link(
                    "Check current pricing",
                    destination: URL(string: "https://aistudio.google.com/docs/models/gemini-4-live#pricing")!)
            }
        }
        Divider()
        HStack(spacing: 26) {
            Toggle("Speak replies aloud", isOn: $app.preferences.liveAudioReplies)
            Toggle("Notice changes", isOn: $app.preferences.liveWatch)
                .disabled(app.preferences.mode != .guide)
                .help("In Guide, comment on screen changes during silence. Extra model use applies.")
        }.toggleStyle(.switch).controlSize(.small)
        if app.preferences.liveWatch {
            caption(
                local
                    ? "Gemma can explain screen changes while you’re quiet. This uses more power."
                    : "Google can respond to new frames while you’re quiet. This can use more tokens.")
        }
        caption(
            "Microphone input pauses during playback to avoid echoes. Turn off the speaker in the bar to interrupt. Live stops when you switch apps or displays."
        )
        if local && app.liveInstalled {
            HStack {
                Button(app.micCheck == nil ? "Test microphone and model" : "Cancel test") {
                    app.testMicrophone()
                }.disabled(app.liveDownload != nil)
                if app.micCheck != nil { ProgressView().controlSize(.small) }
                if !app.checkStatus.isEmpty { caption(app.checkStatus) }
            }
            if app.checkStatus.isEmpty {
                caption(
                    "Plays a brief question through your speakers. The microphone and a sample picture stay on this Mac."
                )
            }
        }
        Divider()
        HStack(spacing: 16) {
            Button {
                app.openPanel()
                app.toggleLive()
            } label: {
                Label("Open Live", systemImage: "waveform")
            }.buttonStyle(Primary()).disabled(
                (local && (!app.liveInstalled || app.liveDownload != nil))
                    || (!local && (!stored || !key.isEmpty)) || app.micCheck != nil)
            Button("Check access") { app.page = .access }.buttonStyle(InlineAction())
            Spacer()
            Text("⇧⌘D in the bar").foregroundStyle(.secondary)
        }
        caption(
            "Each session starts with a sharing prompt. Guide only explains or draws. Review and Assist ask before each step. Full Access acts without review."
        )
    }

    private func save() {
        guard !key.isEmpty else { return }
        do {
            try GeminiLiveKeychain.save(key)
            message = "Key saved in Keychain."
            key = ""
            stored = true
        } catch { message = error.localizedDescription }
    }
}

struct LiveConsent: View {
    let app: AppModel
    @State private var useMicrophone = true
    @Environment(\.colorScheme) private var scheme
    private var local: Bool { app.preferences.liveEngine == .local }
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Label(
                local ? "Use this display on your Mac?" : "Stream this display to Google?",
                systemImage: local ? "macbook" : "network"
            ).font(.system(size: 14, weight: .semibold))
                .foregroundStyle(local ? scheme.strong : scheme.notice)
            Text(
                local
                    ? "Gemma will use the entire display under your pointer and your typed requests on this Mac for up to 30 minutes."
                    : "Gemini Live receives the entire display under your pointer, messages and instructions for up to 9 minutes. Charges may apply even during silence."
            )
            Toggle(isOn: $useMicrophone) {
                Label(
                    useMicrophone
                        ? (local ? "Microphone on · On this Mac" : "Microphone on · Sent to Google")
                        : "Microphone off", systemImage: useMicrophone ? "mic.fill" : "mic.slash"
                )
                .foregroundStyle(useMicrophone ? scheme.notice : scheme.detail)
            }.toggleStyle(.switch).controlSize(.small)
            if !useMicrophone {
                Text("Start with typing only. Press ⌘D in the bar to turn on the microphone.").foregroundStyle(
                    scheme.detail)
            }
            if app.preferences.liveWatch {
                Text(
                    local
                        ? "Guide may comment as the screen changes."
                        : "Proactive video is on. Extra token charges may apply.")
            }
            if let host = app.preferences.liveSettings.destination, app.preferences.mode != .guide {
                Text("Step reviews may share the transcript, app and action with \(host).").foregroundStyle(
                    scheme.notice)
            }
            Text("Hide private windows. Switching apps or pressing Esc twice stops Live.").foregroundStyle(
                scheme.detail)
            HStack(spacing: 14) {
                Button("Live settings") { app.openSettings(.live) }.buttonStyle(InlineAction())
                Spacer()
                Button("Cancel") { app.stop() }.buttonStyle(.plain)
                Button(local ? "Start on Mac" : "Stream to Google") {
                    app.confirmLive(startMuted: !useMicrophone)
                }.buttonStyle(
                    Primary(compact: true))
            }
        }.font(.system(size: 13)).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
            .padding(13).background(scheme.strong.opacity(0.045), in: RoundedRectangle(cornerRadius: 12))
            .padding(.horizontal, 12).padding(.bottom, 10)
    }
}

struct LiveStrip: View {
    let session: LiveSession
    private var fullReply: some View {
        Text(verbatim: session.reply).font(.system(size: 14)).lineSpacing(2)
            .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
    }
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 9) {
                if session.listening && session.working && !session.acceptsVoice {
                    ProgressView().controlSize(.small).frame(width: 42, height: 20)
                        .accessibilityLabel("Thinking")
                } else if session.listening {
                    HStack(spacing: 2) {
                        ForEach(0..<11, id: \.self) { i in
                            Capsule().fill(Color.vermilion).frame(
                                width: 2,
                                height: 3
                                    + min(
                                        15,
                                        session.level * Double([5, 10, 20, 14, 32, 21, 17, 26, 15, 9, 6][i])))
                        }
                    }.frame(height: 20).accessibilityHidden(true)
                } else {
                    ProgressView().controlSize(.small)
                }
                Text(session.engine == .local ? "On Mac" : "Google").fontWeight(.semibold).foregroundStyle(
                    scheme.notice)
                Text(session.displayStatus)
                    .accessibilityLabel("Live status")
                    .accessibilityValue(session.displayStatus)
                    .onChange(of: session.speechSuppressed) { _, paused in
                        if paused {
                            AccessibilityNotification.Announcement(
                                "Microphone open. Speech ignored during reply. Type or press Stop."
                            ).post()
                        }
                    }
                Spacer()
                Text(String(format: "%02d:%02d", session.elapsed / 60, session.elapsed % 60)).monospacedDigit()
                if session.listening {
                    PanelButton(
                        icon: session.muted ? "mic.slash.fill" : "mic.fill",
                        hint: session.muted
                            ? "Resume microphone (⌘D)" : "Mute microphone, keep screen sharing (⌘D)"
                    ) { session.toggleMicrophone() }
                }
                PanelButton(
                    icon: session.playReplies ? "speaker.wave.2.fill" : "speaker.slash",
                    hint: session.playReplies ? "Silence replies" : "Speak replies"
                ) { session.togglePlayback() }
            }.font(.system(size: 12)).foregroundStyle(scheme.detail)
            if !session.heard.isEmpty {
                Text(verbatim: session.heard).font(.system(size: 13)).foregroundStyle(scheme.detail)
                    .lineLimit(2).truncationMode(.head)
            }
            if !session.reply.isEmpty {
                HStack(alignment: .top, spacing: 8) {
                    ViewThatFits(in: .vertical) {
                        fullReply
                        ScrollView { fullReply }.frame(height: 126)
                    }.frame(maxWidth: .infinity, maxHeight: 126, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                    PanelButton(icon: "doc.on.doc", hint: "Copy Live reply") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(session.reply, forType: .string)
                    }
                }
            }
        }.padding(.horizontal, 18).padding(.bottom, 10)
    }
}
