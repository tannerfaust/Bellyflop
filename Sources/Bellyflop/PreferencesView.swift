import AVFoundation
import Flight
import Providers
import Speech
import SwiftUI
import Voice

struct PreferencesView: View {
    @Bindable var app: AppModel
    @Environment(\.colorScheme) private var scheme
    @State private var showShortcuts = false

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 9) {
                    Dive(onTile: true).frame(width: 25, height: 25).padding(5).background(
                        Color.ink, in: RoundedRectangle(cornerRadius: 9))
                    Text("Bellyflop").font(.system(size: 20, weight: .bold)).tracking(-0.65)
                }.padding(.bottom, 23).padding(.leading, 8)
                ForEach(Page.allCases) { page in
                    Button {
                        app.page = page
                    } label: {
                        HStack(spacing: 11) {
                            Image(systemName: page.symbol).font(.system(size: 14, weight: .medium)).frame(
                                width: 18)
                            Text(page.rawValue).fontWeight(app.page == page ? .semibold : .medium)
                            Spacer()
                        }
                        .padding(.leading, 11).frame(height: 35)
                        .background(
                            app.page == page ? scheme.strong.opacity(0.09) : Color.clear,
                            in: RoundedRectangle(cornerRadius: 9)
                        )
                        .foregroundStyle(app.page == page ? scheme.strong : scheme.strong.opacity(0.82))
                        .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
                Spacer()
                if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString")
                    as? String
                {
                    Text("Version " + version).font(.caption).foregroundStyle(scheme.detail).padding(
                        .leading, 10)
                }
                if app.pulling {
                    ProgressView(value: app.pullFraction)
                    Text(app.modelStatus).lineLimit(2).font(.caption)
                }
                if !app.hotkeyIssue.isEmpty {
                    Text(app.hotkeyIssue).font(.caption).foregroundStyle(.orange)
                }
                if app.page == .start {
                    Button {
                        showShortcuts.toggle()
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "keyboard")
                            Text("Keyboard shortcuts").font(.system(size: 12, weight: .medium))
                        }.padding(8).contentShape(Rectangle())
                    }.buttonStyle(.plain).foregroundStyle(scheme.detail).popover(
                        isPresented: $showShortcuts, arrowEdge: .trailing
                    ) {
                        VStack(alignment: .leading, spacing: 14) {
                            Text("Keyboard shortcuts").font(.headline)
                            ForEach(
                                [
                                    ("Show or hide", app.registeredShortcut ?? "Click the wave"),
                                    ("Send request", "Return"), ("Edit suggestion", "⌘Return"),
                                    ("Toggle voice", "⌘D"), ("Live in bar", "⇧⌘D"), ("Open settings", "⌘,"),
                                    ("Stop task", "Esc  Esc"),
                                ], id: \.0
                            ) { item in
                                HStack {
                                    Text(item.0)
                                    Spacer()
                                    Text(item.1).fontWeight(.semibold).monospacedDigit()
                                }
                            }
                        }.frame(width: 230).padding(20)
                    }
                } else {
                    Button {
                        app.openPanel()
                    } label: {
                        HStack {
                            Text("Open bar").font(.system(size: 12, weight: .medium))
                            Spacer()
                            if let shortcut = app.registeredShortcut {
                                Text(shortcut).font(.system(size: 11)).foregroundStyle(.secondary)
                            }
                        }.padding(10).background(
                            .primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 10))
                    }.buttonStyle(.plain)
                }
            }.padding(.horizontal, 13).padding(.top, 45).padding(.bottom, 16).frame(width: 193)
                .background(scheme == .light ? Color(white: 0.957) : Color(white: 0.16))
            Rectangle().fill(scheme == .light ? Color(white: 0.875) : Color(white: 0.24)).frame(width: 1)
            ScrollView {
                VStack(alignment: .leading, spacing: app.page == .start ? 16 : 19) {
                    switch app.page {
                    case .start: start
                    case .practice: PracticeView(app: app)
                    case .live: LiveSettings(app: app).onDisappear { app.micCheck?.cancel() }
                    case .models:
                        ModelsView(app: app, classifier: $app.showActionChecks)
                            .onDisappear { app.showActionChecks = false }
                    case .control: controls
                    case .access: AccessView(app: app)
                    case .journal: session
                    }
                }.padding(.horizontal, 34).padding(.top, 43).padding(.bottom, 27)
            }.id(app.page).scrollBounceBehavior(.basedOnSize)
                .frame(maxWidth: .infinity, maxHeight: .infinity).background(
                    scheme == .light ? Color.white : Color(white: 0.107))
        }.ignoresSafeArea().tint(scheme.strong)
    }

    @ViewBuilder private var start: some View {
        PoolArt()
        VStack(alignment: .leading, spacing: 5) {
            Text("Start with a command").font(.system(size: 28, weight: .semibold)).tracking(-0.8)
            Text("Type a request and press Return. Press Esc twice to stop.")
                .font(.system(size: 14)).foregroundStyle(scheme.detail).fixedSize(
                    horizontal: false, vertical: true)
        }
        HStack(spacing: 18) {
            Button {
                app.openPanel()
            } label: {
                HStack(spacing: 12) {
                    Text("Open command bar")
                    if let shortcut = app.registeredShortcut { Text(shortcut).opacity(0.82) }
                }
            }.buttonStyle(Primary())
            Button("Check permissions") { app.page = .access }.buttonStyle(InlineAction())
        }
        Divider()
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                Text("Built-in commands").font(.headline)
                Spacer()
                Text(
                    app.preferences.mode == .guide
                        ? "Guide · No app control"
                        : app.preferences.useClassifier
                            ? "AI checks actions before they run" : "No model or key needed"
                )
                .font(.callout).foregroundStyle(scheme.detail)
            }
            if app.preferences.mode == .guide {
                example("function", "What is 17 times 19?", "Calculate on this Mac")
                example("square.and.pencil", "Note Take a break", "Put a note on your screen")
            } else {
                example("app", "Open Calculator", "Launch an app by name")
                example(
                    "rectangle.and.pencil.and.ellipsis", "Put London in City",
                    "Match an empty field by its label")
                example(
                    "keyboard", "Type Hello",
                    app.preferences.mode == .fullAccess
                        ? "Types immediately in the selected field"
                        : "Click a text field first, then review the edit")
            }
        }
        Divider()
        VStack(alignment: .leading, spacing: 9) {
            Text("Your AI settings").font(.headline)
            modelRow("cpu", "Other requests", summary(app.preferences.planner), .models)
            modelRow(
                "mic", "Voice commands",
                .voice(
                    app.preferences, installed: app.speechInstalled,
                    helper: app.previewing || SpeechWeights.executable != nil), .control)
            modelRow("waveform", "Live", .live(app.preferences.liveEngine, installed: app.liveInstalled), .live)
            if app.preferences.useClassifier && app.preferences.mode != .guide {
                modelRow(
                    "checkmark.shield", "Action checks", summary(app.preferences.classifier), .models,
                    actionChecks: true)
            }
        }
    }

    private func example(_ icon: String, _ command: String, _ explanation: String) -> some View {
        Button {
            app.tryExample(command)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: icon).frame(width: 18).foregroundStyle(scheme.detail)
                Text(command).fontWeight(.medium)
                Spacer()
                Text(explanation).font(.callout).foregroundStyle(scheme.detail).multilineTextAlignment(
                    .trailing)
                Image(systemName: "arrow.up.left").font(.caption).foregroundStyle(scheme.detail)
            }.contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityHint("Puts this command in the bar. Press Return to run it.")
    }

    private func summary(_ route: Route) -> ModelSummary {
        .route(route, installed: app.installed, models: app.listedModels(for: route))
    }

    private func modelRow(
        _ icon: String, _ label: String, _ model: ModelSummary, _ page: Page, actionChecks: Bool = false
    ) -> some View {
        Button {
            app.showActionChecks = actionChecks
            app.page = page
        } label: {
            HStack(spacing: 10) {
                Image(systemName: icon).frame(width: 18).foregroundStyle(scheme.detail)
                Text(label).fontWeight(.medium).fixedSize()
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 2) {
                    Text(verbatim: model.name).lineLimit(1).truncationMode(.middle)
                    Text(verbatim: model.detail).font(.callout).foregroundStyle(scheme.detail)
                        .multilineTextAlignment(.trailing).fixedSize(horizontal: false, vertical: true)
                }
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(scheme.detail)
            }.contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityHint("Open \(page.rawValue) settings")
    }

    @ViewBuilder private var controls: some View {
        Heading("Controls", "Choose how Bellyflop works alongside you.")
        Row("Open or hide") {
            Picker("", selection: $app.preferences.shortcut) {
                ForEach(Shortcut.allCases, id: \.self) { Text($0.rawValue) }
            }.labelsHidden().frame(width: 170)
        }
        Row("Bar position") {
            Picker("", selection: $app.preferences.dock) {
                ForEach(DockPoint.allCases, id: \.self) { Text($0.rawValue.capitalized) }
            }.labelsHidden().pickerStyle(.segmented).frame(width: 248)
        }
        Toggle("Return focus to the bar after answers", isOn: $app.preferences.keepFocus)
        Divider()
        Row("Control mode") {
            Picker("", selection: $app.preferences.mode) {
                ForEach(Mode.allCases, id: \.self) { Text($0.title) }
            }.labelsHidden().pickerStyle(.segmented).frame(width: 318)
        }
        caption(modeDescription)
        Row("Action speed") {
            Picker("", selection: $app.preferences.pace) {
                ForEach(Pace.allCases, id: \.self) { Text($0.rawValue.capitalized) }
            }.labelsHidden().pickerStyle(.segmented).frame(width: 274)
        }
        Row("Steps per task") {
            Stepper("\(app.preferences.maxSteps)", value: $app.preferences.maxSteps, in: 1...40)
        }
        Row("Requests per session") {
            Stepper("\(app.preferences.maxCalls)", value: $app.preferences.maxCalls, in: 2...200, step: 2)
        }
        Divider()
        SpeechSettings(app: app)
        Editor(
            title: "Custom instructions", hint: "Use Safari for browsing. Explain steps in plain English.",
            text: $app.preferences.instructions)
        caption("Instructions stay in preferences and go to your chosen planner. Leave out secrets.")
    }

    private var modeDescription: String {
        switch app.preferences.mode {
        case .guide: "Only explain and annotate. All app control is blocked."
        case .review: "Review model actions before they run. Direct launch and scroll commands run immediately."
        case .assist:
            "Allow navigation, scrolling and named launches. Review other app launches, clicks, drags, typing and other shortcuts."
        case .fullAccess:
            "Commands, model steps and Live actions run without review, even after relaunch. They can send messages or delete data. Classifier blocks, sharing prompts and limits still apply. Press Escape twice to stop."
        }
    }

    @ViewBuilder private var session: some View {
        Heading("Session", "Recent turns stay in memory until you reset or quit.")
        HStack {
            VStack(alignment: .leading, spacing: 5) {
                Text("\(app.calls) of \(app.preferences.maxCalls) requests").font(.headline)
                Text("\(app.tokens.formatted()) reported tokens").foregroundStyle(.secondary)
            }
            Spacer()
            Button("New session") { app.reset() }.disabled(app.history.isEmpty && app.calls == 0)
        }
        ProgressView(value: Double(app.calls), total: Double(max(1, app.preferences.maxCalls)))
        caption(
            "The bar pauses halfway through the request budget. A new session clears history, drawings, remote consent and usage counters."
        )
        Divider()
        if app.history.isEmpty {
            Text("No commands yet.").foregroundStyle(.secondary)
            Text(Command.help).lineSpacing(4).textSelection(.enabled)
        } else {
            ForEach(Array(app.history.enumerated().reversed()), id: \.offset) { _, text in
                Text(verbatim: text).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                Divider()
            }
        }
    }
}

struct Heading: View {
    let title: String
    let detail: String
    init(_ title: String, _ detail: String) {
        self.title = title
        self.detail = detail
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: 27, weight: .bold)).tracking(-0.7)
            Text(detail).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}
struct Row<Content: View>: View {
    let title: String
    let content: Content
    init(_ title: String, @ViewBuilder _ content: () -> Content) {
        self.title = title
        self.content = content()
    }
    var body: some View {
        HStack {
            Text(title).fontWeight(.medium)
            Spacer()
            content
        }
    }
}
func caption(_ text: String) -> some View {
    Text(text).font(.system(size: 12)).lineSpacing(2).foregroundStyle(.secondary).fixedSize(
        horizontal: false, vertical: true)
}
struct Editor: View {
    let title: String
    let hint: String
    @Binding var text: String
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title).fontWeight(.medium)
            TextField(hint, text: $text, axis: .vertical).textFieldStyle(.plain).lineLimit(3...8)
                .padding(10).background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 9))
        }
    }
}

struct AccessView: View {
    @Bindable var app: AppModel
    @State private var screen = false
    @State private var control = false
    @State private var mic = false
    @State private var speech = false

    var body: some View {
        Heading(
            "Access",
            "You can type commands and open apps without granting permissions. Enable only what you plan to use."
        )
        Row("Screen context") {
            Picker("", selection: $app.preferences.sight) {
                ForEach(Sight.allCases, id: \.self) { Text($0.rawValue.capitalized) }
            }.labelsHidden().pickerStyle(.segmented).frame(width: 232)
        }
        caption(
            "For regular commands, Text reads visible words and Vision adds a picture. Off still shares the app name. Live asks separately to share your pointer’s entire display."
        )
        Divider()
        permission("Screen Recording", "Read text and locate controls.", screen, "Privacy_ScreenCapture") {
            _ = CGRequestScreenCaptureAccess()
            refresh()
        }
        permission(
            Self.accessName, "Click, type and detect keyboard takeover.", control, "Privacy_Accessibility"
        ) {
            if AXIsProcessTrusted() {
                _ = CGRequestPostEventAccess()
            } else {
                let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
                _ = AXIsProcessTrustedWithOptions(options)
            }
            refresh()
        }
        permission("Microphone", "Listen during voice, Live or a microphone test.", mic, "Privacy_Microphone") {
            guard AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined else {
                openPrivacy("Privacy_Microphone")
                return
            }
            Task { @MainActor in
                _ = await AVCaptureDevice.requestAccess(for: .audio)
                refresh()
            }
        }
        if app.preferences.voiceEngine == .apple {
            permission(
                "Speech Recognition", "Transcribe on this Mac with Apple Speech.", speech,
                "Privacy_SpeechRecognition"
            ) {
                guard SFSpeechRecognizer.authorizationStatus() == .notDetermined else {
                    openPrivacy("Privacy_SpeechRecognition")
                    return
                }
                SFSpeechRecognizer.requestAuthorization { _ in
                    Task { @MainActor in refresh() }
                }
            }
        } else {
            Label("Whisper uses the microphone without Apple Speech.", systemImage: "waveform").font(.callout)
        }
        Divider()
        caption(
            "If a switch looks on but the check stays empty, quit and reopen Bellyflop. After a build change, select the current copy in System Settings. Keep private windows out of view."
        )
        HStack {
            Button("Show app in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
            }
            Spacer()
            Button("Refresh") { refresh() }
        }
        .onAppear { refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refresh()
        }
    }
    static var accessName: String {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        if version.majorVersion == 27 && version.minorVersion < 3 { return "Device Control and Data Access" }
        return "Accessibility"
    }
    private func openPrivacy(_ link: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(link)") {
            NSWorkspace.shared.open(url)
        }
    }
    private func refresh() {
        guard !app.previewing else { return }
        screen = CGPreflightScreenCaptureAccess()
        control = AXIsProcessTrusted() && CGPreflightPostEventAccess()
        mic = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        speech = SFSpeechRecognizer.authorizationStatus() == .authorized
    }
    private func permission(
        _ title: String, _ note: String, _ ready: Bool, _ link: String, _ action: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 12) {
            Image(systemName: ready ? "checkmark.circle.fill" : "circle.dashed").foregroundStyle(
                ready ? Color.green : .secondary)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).fontWeight(.medium)
                caption(note)
            }
            Spacer()
            if !ready {
                Button("Request", action: action).accessibilityLabel("Request " + title)
            }
            Button {
                openPrivacy(link)
            } label: {
                Image(systemName: "arrow.up.forward.square")
            }.buttonStyle(.plain).help("Open System Settings").accessibilityLabel("Open " + title + " settings")
        }
    }
}
