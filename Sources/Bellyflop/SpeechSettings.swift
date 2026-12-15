import SwiftUI
import Voice

struct SpeechSettings: View {
    @Bindable var app: AppModel
    @State private var locales = [Locale]()
    @State private var installed = SpeechWeights.installed
    @State private var download: Task<Void, Never>?
    @State private var issue = ""

    var body: some View {
        Row("Speech recognition") {
            Picker("", selection: $app.preferences.voiceEngine) {
                ForEach(SpeechEngine.allCases, id: \.self) { Text($0.rawValue) }
            }.labelsHidden().pickerStyle(.segmented).frame(width: 274)
        }
        if app.preferences.voiceEngine == .apple {
            Row("Voice language") {
                Picker("", selection: $app.preferences.locale) {
                    if !locales.contains(where: { $0.identifier == app.preferences.locale }) {
                        Text(app.preferences.locale).tag(app.preferences.locale)
                    }
                    ForEach(locales, id: \.identifier) { locale in
                        Text(
                            Locale.current.localizedString(forIdentifier: locale.identifier)
                                ?? locale.identifier
                        ).tag(locale.identifier)
                    }
                }.labelsHidden().frame(width: 248)
            }.task { if !app.previewing { locales = VoiceController.supportedLocales } }
            Toggle("Start safe steps while I speak", isOn: $app.preferences.early)
            caption(
                "A stable phrase can launch a familiar app or clear drawings. Clicking and typing wait for the whole request. Use ⌘D to mute or unmute."
            )
        } else {
            if SpeechWeights.executable == nil {
                caption(
                    "This build needs whisper-cli. Install whisper.cpp with Homebrew or build the bundled version."
                )
            }
            Row("Speech model") {
                if let custom = app.preferences.speechModel {
                    Text(custom.lastPathComponent).lineLimit(1).truncationMode(.middle)
                    Button("Use default") { app.preferences.speechModel = nil }
                } else if installed {
                    Label("Whisper Base", systemImage: "checkmark.circle.fill")
                } else if let download {
                    ProgressView().controlSize(.small)
                    Button("Cancel") { download.cancel() }
                } else {
                    Button("Get Base · 148 MB") { install() }
                }
                Button("Choose file…") { browse() }
            }
            if !issue.isEmpty { Text(issue).foregroundStyle(.orange) }
            caption(
                "Speak, then pause. Whisper detects the language and transcribes each phrase on this Mac. Only microphone access is needed. Choose a trusted whisper.cpp GGML .bin file for another model."
            )
        }
    }

    private func install() {
        issue = ""
        download = Task {
            defer { download = nil }
            do {
                try await SpeechWeights.install()
                installed = true
            } catch { if !Task.isCancelled { issue = error.localizedDescription } }
        }
    }
    private func browse() {
        let dialog = NSOpenPanel()
        dialog.title = "Choose whisper.cpp weights"
        dialog.canChooseDirectories = false
        dialog.allowsMultipleSelection = false
        if dialog.runModal() == .OK, let url = dialog.url {
            guard url.pathExtension.lowercased() == "bin" else {
                issue = "Choose a GGML .bin file."
                return
            }
            issue = ""
            app.preferences.speechModel = url
        }
    }
}
