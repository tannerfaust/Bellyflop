import Accessibility
import Flight
import SwiftUI

struct PanelView: View {
    @Bindable var app: AppModel
    @FocusState private var editing: Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.displayScale) private var scale
    @Environment(\.colorSchemeContrast) private var contrast
    private var stroke: Color { scheme.strong.opacity(contrast == .increased ? 0.46 : 0.145) }
    private var surface: RoundedRectangle { RoundedRectangle(cornerRadius: 19, style: .continuous) }
    private var canSubmit: Bool { app.canSubmitDraft }
    private var busy: Bool { app.phase.active || app.phase == .paused || app.live != nil }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Dive().frame(width: 28, height: 28).overlay(Grip().frame(width: 32, height: 32)).help(
                    "Drag to a top corner or the center")
                TextField("", text: $app.draft)
                    .font(.system(size: 16, weight: .regular)).textFieldStyle(.plain)
                    .background(alignment: .leading) {
                        if app.draft.isEmpty {
                            Text(
                                app.live.map { $0.acceptsVoice ? "Speak or type…" : "Type a request…" }
                                    ?? (busy ? "Change direction…" : "Ask Bellyflop…")
                            )
                            .font(.system(size: 16)).foregroundStyle(scheme.detail)
                            .allowsHitTesting(false).accessibilityHidden(true)
                        }
                    }
                    .focused($editing).onSubmit { app.submitDraft() }
                    .accessibilityLabel("Command")
                if app.live == nil && !app.confirmingLive {
                    if !app.listening && !app.starting && !busy {
                        Button {
                            app.toggleLive()
                        } label: {
                            Label("Live", systemImage: "waveform")
                                .font(.system(size: 12, weight: .semibold))
                                .padding(.horizontal, 9).frame(height: 28)
                                .background(scheme.strong.opacity(0.065), in: Capsule())
                        }.buttonStyle(.plain).fixedSize()
                            .accessibilityLabel("Start Live (⇧⌘D)")
                            .help("Share your display and talk about it (⇧⌘D)")
                    }
                    PanelButton(
                        icon: app.listening ? "mic.fill" : app.starting ? "ellipsis" : "mic",
                        hint: app.listening ? "Mute (⌘D)" : "Start voice (⌘D)",
                        color: app.listening ? scheme.notice : scheme.strong
                    ) { app.toggleVoice() }
                }
                if busy {
                    Button {
                        app.stop()
                    } label: {
                        Label("Stop", systemImage: "stop.fill").font(.system(size: 12, weight: .semibold))
                            .padding(.horizontal, 11).frame(height: 29).background(
                                scheme.strong.opacity(0.07), in: RoundedRectangle(cornerRadius: 8)
                            )
                            .foregroundStyle(scheme.notice)
                    }.buttonStyle(.plain).help("Stop the task and microphone (Esc twice)")
                }
                if !busy || (canSubmit && app.pendingBudget == nil) {
                    Button {
                        app.submit()
                    } label: {
                        Image(systemName: "arrow.up").font(.system(size: 15, weight: .bold)).foregroundStyle(
                            canSubmit ? scheme.reversed : scheme.detail.opacity(0.64)
                        )
                        .frame(width: 30, height: 30).background(
                            canSubmit ? scheme.strong : scheme.strong.opacity(0.07), in: Circle())
                    }.buttonStyle(.plain).disabled(!canSubmit).accessibilityLabel("Send")
                }
            }
            .padding(.horizontal, 16).padding(.top, 13).padding(.bottom, 12)
            if !busy && !app.listening && !app.starting && !app.confirmingLive && app.voiceIssue.isEmpty {
                suggestions
            }
            if let live = app.live { LiveStrip(session: live) }
            if app.confirmingLive { LiveConsent(app: app) }
            if app.listening {
                HStack(spacing: 10) {
                    HStack(spacing: 2) {
                        ForEach(0..<9, id: \.self) { n in
                            Capsule().fill(Color.vermilion).frame(
                                width: 2,
                                height: 3
                                    + min(16, app.volume * Double([7, 16, 28, 20, 32, 24, 19, 13, 11][n])))
                        }
                    }.frame(height: 20)
                    Text(app.transcript.isEmpty ? "Listening on this Mac…" : app.transcript)
                        .lineLimit(3).font(.system(size: 13)).foregroundStyle(scheme.strong)
                    if app.sampling {
                        Label("Reading labels", systemImage: "text.viewfinder").font(.caption)
                            .foregroundStyle(scheme.notice).fixedSize()
                    }
                }.padding(.horizontal, 19).padding(.bottom, 10)
            }
            if !app.voiceIssue.isEmpty {
                HStack {
                    Text(app.voiceIssue).foregroundStyle(scheme.notice).fixedSize(
                        horizontal: false, vertical: true)
                    Spacer()
                    PanelButton(icon: "xmark", hint: "Dismiss voice error") { app.voiceIssue = "" }
                }.padding(.horizontal, 16).padding(.bottom, 8)
            }
            status
            if !app.budgetNotice.isEmpty {
                Text(app.budgetNotice).font(.system(size: 11).monospacedDigit()).foregroundStyle(scheme.detail)
                    .padding(.horizontal, 18).padding(.bottom, 7)
                    .accessibilityLabel("Session usage " + app.budgetNotice)
            }
            Rectangle().fill(stroke).frame(height: 1 / scale).padding(.horizontal, 15)
            HStack(spacing: 12) {
                if app.live != nil || app.confirmingLive {
                    Label(app.preferences.mode == .guide ? "Guide" : "Review", systemImage: "cursorarrow")
                    Label("Vision", systemImage: "display")
                    Spacer()
                    Button(app.preferences.liveEngine == .google ? "Gemini 4 Live" : "Gemma 4 E2B") {
                        app.openSettings(.live)
                    }
                    .buttonStyle(.plain).help("Stop and open Live settings")
                } else {
                    panelMenu(app.preferences.mode.rawValue.capitalized, symbol: "cursorarrow") {
                        ForEach(Mode.allCases, id: \.self) { mode in
                            Button(
                                mode == .guide
                                    ? "Guide · Explain only"
                                    : mode == .review
                                        ? "Review · Ask before edits" : "Assist · Faster navigation"
                            ) {
                                app.preferences.mode = mode
                            }
                        }
                    }
                    panelMenu(
                        app.preferences.sight == .off
                            ? "Screen off" : app.preferences.sight.rawValue.capitalized,
                        symbol: app.preferences.sight == .off ? "eye.slash" : "display"
                    ) {
                        ForEach(Sight.allCases, id: \.self) { sight in
                            Button(
                                sight == .off ? "Screen off" : sight == .text ? "Read text" : "Vision + text"
                            ) {
                                app.preferences.sight = sight
                            }
                        }
                    }
                    Spacer(minLength: 0)
                    Button {
                        app.openSettings(.models)
                    } label: {
                        HStack(spacing: 5) {
                            Image(
                                systemName: app.preferences.destinations.isEmpty ? "desktopcomputer" : "network"
                            )
                            Text(
                                app.preferences.destinations.isEmpty
                                    ? localModelLabel
                                    : app.preferences.destinations.joined(separator: " + ")
                            )
                            .lineLimit(1).truncationMode(.middle)
                        }.foregroundStyle(app.preferences.destinations.isEmpty ? scheme.detail : scheme.notice)
                    }.buttonStyle(.plain).help("Models and routing")
                }
                PanelButton(icon: "gearshape", hint: "Settings (⌘,)") { app.openSettings(.start) }
                PanelButton(icon: "xmark", hint: "Close and stop") { app.hidePanel() }
            }
            .font(.system(size: 11.5, weight: .medium)).foregroundStyle(scheme.detail)
            .padding(.leading, 18).padding(.trailing, 11).padding(.vertical, 5)
        }
        .foregroundStyle(scheme.strong).tint(scheme.strong).frame(width: 508)
        .fixedSize(horizontal: false, vertical: true)
        .background(scheme.panel, in: surface)
        .overlay(surface.strokeBorder(stroke, lineWidth: 1 / scale).allowsHitTesting(false))
        .onGeometryChange(for: CGFloat.self) {
            $0.size.height
        } action: { height in
            app.resize(height)
        }
        .onChange(of: app.focusID, initial: true) { _, _ in editing = true }
        .onChange(of: app.live != nil && app.phase == .paused) { _, interrupted in
            if interrupted {
                AccessibilityNotification.Announcement("Step interrupted. Screen still on. Stop ends Live.")
                    .post()
            }
        }
    }

    private var localModelLabel: String {
        let planner = app.preferences.planner
        let managed =
            planner.connection == .managed
            && (!app.preferences.useClassifier || app.preferences.classifier.connection == .managed)
        let name = planner.model == "qwen3.5:2b" ? "Qwen 3.5 2B" : planner.title
        return (managed ? "On Mac · " : "Server · ") + name
    }

    @ViewBuilder private var suggestions: some View {
        if app.phase == .idle {
            if app.preferences.mode == .guide {
                HStack(spacing: 7) {
                    Text("Guide only explains.")
                    Button("Switch to Review to control apps") { app.preferences.mode = .review }
                        .buttonStyle(.plain).fontWeight(.semibold).foregroundStyle(scheme.strong)
                }.font(.callout).foregroundStyle(scheme.detail).padding(.leading, 18).padding(.bottom, 11)
            } else if app.draft.isEmpty {
                HStack(spacing: 16) {
                    ForEach(AppModel.Starter.allCases, id: \.self) { starter in
                        Button {
                            app.prepare(starter)
                        } label: {
                            Label(starter.rawValue, systemImage: starter.icon)
                        }.buttonStyle(.plain).help("Prepare a command for you to review")
                    }
                }.font(.system(size: 12, weight: .medium)).foregroundStyle(scheme.detail)
                    .padding(.leading, 18).padding(.bottom, 12)
            } else if let hint = draftHint {
                Text(hint).font(.system(size: 12)).foregroundStyle(scheme.detail)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 18).padding(.bottom, 11)
            }
        }
    }

    private var draftHint: String? {
        let draft = app.draft.lowercased()
        if draft.hasPrefix("type ") || draft.hasPrefix("type:") {
            return "Click the destination field first. Return here with " + app.preferences.shortcut.rawValue
                + " and review the text before typing."
        }
        if draft.hasPrefix("search for ") {
            return "Enter a phrase. Bellyflop opens Find in this app and asks before typing."
        }
        if draft == "open safari" { return "Press Return to open Safari." }
        return nil
    }

    private func panelMenu<Content: View>(_ name: String, symbol: String, @ViewBuilder content: () -> Content)
        -> some View
    {
        Menu(content: content) {
            HStack(spacing: 4) {
                Image(systemName: symbol)
                Text(name)
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold))
            }.foregroundStyle(scheme.detail).fixedSize()
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help(name)
    }

    @ViewBuilder private var status: some View {
        switch app.phase {
        case .idle: EmptyView()
        case .approval(let request):
            VStack(alignment: .leading, spacing: 10) {
                Label(request.title, systemImage: "hand.raised.fill").foregroundStyle(scheme.notice)
                    .font(.system(size: 13, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
                result(request.detail)
                if request.kind == .budget {
                    Text(
                        app.live == nil
                            ? "Return to continue  ·  ⌘D to continue with voice"
                            : "Live sharing continues. Return to continue review or Stop to end sharing."
                    ).font(.callout).foregroundStyle(scheme.detail)
                }
                HStack {
                    Button(app.live == nil ? "Cancel" : "Stop Live") { app.stop() }.buttonStyle(.plain)
                    Spacer()
                    Button(request.button) { app.runner.approve(request) }.id(request.id).buttonStyle(
                        Primary(compact: true))
                }
            }.padding(12).background(scheme.strong.opacity(0.049), in: RoundedRectangle(cornerRadius: 13))
                .padding(.horizontal, 12).padding(.bottom, 11)
        case .running(let title):
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text(title).foregroundStyle(scheme.detail).lineLimit(2)
            }.padding(.horizontal, 19).padding(.bottom, 11)
        case .paused:
            HStack {
                Text(app.live == nil ? "Paused for you" : "Step interrupted · Screen still on").foregroundStyle(
                    scheme.detail)
                Spacer()
                if app.live != nil {
                    Button("Dismiss") { app.runner.stop() }.buttonStyle(.plain)
                        .accessibilityHint("Keeps Live running")
                } else {
                    Button("Edit request") { app.restoreDraft() }.buttonStyle(.plain)
                    if app.canResume { Button("Resume") { app.resume() }.buttonStyle(Primary(compact: true)) }
                }
            }.padding(.horizontal, 18).padding(.bottom, 10)
        case .done(let message):
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 4) {
                    switch app.runner.resultKind {
                    case .reply: EmptyView()
                    case .clarification:
                        Text("Model question").font(.caption).foregroundStyle(scheme.detail)
                    case .unverifiedReport:
                        Text("Model report · Check the result in the app")
                            .font(.caption).foregroundStyle(scheme.notice)
                    }
                    result(message)
                }
                PanelButton(icon: "doc.on.doc", hint: "Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(message, forType: .string)
                }
            }.padding(.leading, 19).padding(.trailing, 11).padding(.bottom, 10)
        case .failed(let issue):
            HStack {
                result(issue).foregroundStyle(scheme.notice)
                if app.live != nil {
                    PanelButton(icon: "xmark", hint: "Dismiss") { app.runner.stop() }
                } else {
                    Button("Edit request") { app.restoreDraft() }
                        .buttonStyle(.plain).font(.callout.weight(.medium)).fixedSize()
                }
            }.padding(.leading, 19).padding(.trailing, 11).padding(.bottom, 10)
        }
    }
    private func result(_ message: String) -> some View {
        ViewThatFits(in: .vertical) {
            messageText(message)
            ScrollView { messageText(message) }.frame(height: 172)
        }.frame(maxWidth: .infinity, maxHeight: 172, alignment: .leading).fixedSize(
            horizontal: false, vertical: true)
    }

    private func messageText(_ message: String) -> some View {
        Text(verbatim: message).font(.system(size: 14)).lineSpacing(2.5)
            .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).fixedSize(
                horizontal: false, vertical: true)
    }
}

private struct Grip: NSViewRepresentable {
    func makeNSView(context: Context) -> DragView { DragView() }
    func updateNSView(_ nsView: DragView, context: Context) {}
    final class DragView: NSView {
        // Track the release explicitly. NSWindow.performDrag returns before a
        // drag is complete and the system may consume the final mouseUp.
        private var anchor: NSPoint?
        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) {
            anchor = event.locationInWindow
        }
        override func mouseDragged(with event: NSEvent) {
            guard let anchor, let panel = window as? Deck else { return }
            let pointer = panel.convertPoint(toScreen: event.locationInWindow)
            panel.setFrameOrigin(NSPoint(x: pointer.x - anchor.x, y: pointer.y - anchor.y))
        }
        override func mouseUp(with event: NSEvent) {
            guard anchor != nil else { return }
            anchor = nil
            (window as? Deck)?.didDrop()
        }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
    }
}
