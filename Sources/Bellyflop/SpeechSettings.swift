import SwiftUI
import Voice

struct SpeechSettings: View {
    @Bindable var app: AppModel
    @State private var locales = [Locale]()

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
                } else if app.speechInstalled {
                    Label("Whisper Base", systemImage: "checkmark.circle.fill")
                } else if let download = app.speechDownload {
                    ProgressView().controlSize(.small)
                    Button("Cancel") { download.cancel() }
                } else {
                    Button("Get Base · 148 MB") { app.installSpeech() }
                }
                Button("Choose file…") { browse() }.disabled(app.speechDownload != nil)
            }
            if !app.speechInstallIssue.isEmpty { Text(app.speechInstallIssue).foregroundStyle(.orange) }
            Toggle("Show words as I speak", isOn: $app.preferences.whisperPreviews)
            caption(
                "Whisper detects the language locally. Previews use more power. Pause to submit the full phrase. Only microphone access is needed. Choose a trusted GGML .bin file for another model."
            )
        }
        Toggle("Compare labels while I speak in Guide", isOn: $app.preferences.voiceGuide)
        caption(
            "With built-in Ollama and Text or Vision, sample screen text during a phrase. Ask what changed. Earlier labels stay on this Mac and are discarded after the request."
        )
    }

    private func browse() {
        let dialog = NSOpenPanel()
        dialog.title = "Choose whisper.cpp weights"
        dialog.canChooseDirectories = false
        dialog.allowsMultipleSelection = false
        if dialog.runModal() == .OK, let url = dialog.url {
            guard url.pathExtension.lowercased() == "bin" else {
                app.speechInstallIssue = "Choose a GGML .bin file."
                return
            }
            app.speechInstallIssue = ""
            app.preferences.speechModel = url
        }
    }
}
