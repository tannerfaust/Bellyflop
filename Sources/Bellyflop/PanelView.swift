import Flight
import SwiftUI

struct PanelView: View {
    @Bindable var app: AppModel
    @FocusState private var editing: Bool
    private var canSubmit: Bool { !app.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var busy: Bool { app.phase.active || app.phase == .paused }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 9) {
                Dive().frame(width: 31, height: 31).overlay(Grip()).help("Drag to a top corner or the center")
                TextField("", text: $app.draft)
                    .font(.system(size: 16, weight: .regular)).textFieldStyle(.plain)
                    .background(alignment: .leading) {
                        if app.draft.isEmpty {
                            Text(busy ? "Change direction…" : "Ask or give a command…")
                                .font(.system(size: 16)).foregroundStyle(.white.opacity(0.67))
                                .allowsHitTesting(false).accessibilityHidden(true)
                        }
                    }
                    .focused($editing).onSubmit { app.submit() }
                    .accessibilityLabel("Command")
                PanelButton(
                    icon: app.listening ? "mic.fill" : app.starting ? "ellipsis" : "mic",
                    hint: app.listening ? "Mute (⌘D)" : "Start voice (⌘D)",
                    color: app.listening ? .sun : .white.opacity(0.88)
                ) { app.toggleVoice() }
                if busy {
                    Button {
                        app.stop()
                    } label: {
                        Label("Stop", systemImage: "stop.fill").font(.system(size: 12, weight: .semibold))
                            .padding(.horizontal, 11).frame(height: 29).background(
                                Color(red: 0.77, green: 0.17, blue: 0.21), in: Capsule())
                    }.buttonStyle(.plain).help("Stop the task and microphone (Esc twice)")
                }
                if !busy || canSubmit {
                    Button {
                        app.submit()
                    } label: {
                        Image(systemName: "arrow.up").font(.system(size: 15, weight: .bold)).foregroundStyle(
                            canSubmit ? Color.ink : .white.opacity(0.5)
                        )
                        .frame(width: 30, height: 30).background(
                            canSubmit ? Color.sky : Color.white.opacity(0.12), in: Circle())
                    }.buttonStyle(.plain).disabled(!canSubmit).accessibilityLabel("Send")
                }
            }
            .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 10)
            if app.listening {
                HStack(spacing: 10) {
                    HStack(spacing: 2) {
                        ForEach(0..<9, id: \.self) { n in
                            Capsule().fill(Color.sun).frame(
                                width: 2,
                                height: 3
                                    + min(16, app.volume * Double([7, 16, 28, 20, 32, 24, 19, 13, 11][n])))
                        }
                    }.frame(height: 20)
                    Text(app.transcript.isEmpty ? "Listening on this Mac" : app.transcript)
                        .lineLimit(3).font(.system(size: 13)).foregroundStyle(Color.sun)
                }.padding(.horizontal, 19).padding(.bottom, 10)
            }
            if !app.voiceIssue.isEmpty {
                HStack {
                    Text(app.voiceIssue).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    PanelButton(icon: "xmark", hint: "Dismiss voice error") { app.voiceIssue = "" }
                }.padding(.horizontal, 16).padding(.bottom, 8)
            }
            status
            Rectangle().fill(.white.opacity(0.12)).frame(height: 1).padding(.horizontal, 15)
            HStack(spacing: 10) {
                panelMenu(app.preferences.mode.rawValue.capitalized, symbol: "cursorarrow") {
                    ForEach(Mode.allCases, id: \.self) { mode in
                        Button(mode.rawValue.capitalized) { app.preferences.mode = mode }
                    }
                }
                panelMenu(
                    app.preferences.sight == .off ? "Screen off" : app.preferences.sight.rawValue.capitalized,
                    symbol: "display"
                ) {
                    ForEach(Sight.allCases, id: \.self) { sight in
                        Button(sight == .off ? "Screen off" : sight == .text ? "Read text" : "Vision + text") {
                            app.preferences.sight = sight
                        }
                    }
                }
                Spacer(minLength: 0)
                Button {
                    app.openSettings(.models)
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: app.preferences.destinations.isEmpty ? "desktopcomputer" : "network")
                        Text(
                            app.preferences.destinations.isEmpty
                                ? app.preferences.planner.title
                                : app.preferences.destinations.joined(separator: " + ")
                        )
                        .lineLimit(1).truncationMode(.middle)
                    }.foregroundStyle(app.preferences.destinations.isEmpty ? Color.sky : .sun)
                }.buttonStyle(.plain).help("Models and routing")
                PanelButton(icon: "gearshape", hint: "Settings (⌘,)") { app.openSettings(.control) }
                PanelButton(icon: "xmark", hint: "Close and stop") { app.hidePanel() }
            }
            .font(.system(size: 11.5, weight: .medium)).foregroundStyle(.white.opacity(0.76))
            .padding(.leading, 18).padding(.trailing, 11).padding(.vertical, 5)
        }
        .foregroundStyle(.white).tint(Color.sky).frame(width: 508).fixedSize(horizontal: false, vertical: true)
        .background(
            LinearGradient(
                colors: [Color(red: 0.13, green: 0.15, blue: 0.225), Color.ink], startPoint: .top,
                endPoint: .bottom),
            in: RoundedRectangle(cornerRadius: 23, style: .continuous)
        )
        .overlay(RoundedRectangle(cornerRadius: 23, style: .continuous).strokeBorder(.white.opacity(0.18)))
        .environment(\.colorScheme, .dark)
        .onGeometryChange(for: CGFloat.self) {
            $0.size.height
        } action: { height in
            app.resize(height)
        }
        .onChange(of: app.focusID, initial: true) { _, _ in editing = true }
    }

    private func panelMenu<Content: View>(_ name: String, symbol: String, @ViewBuilder content: () -> Content)
        -> some View
    {
        Menu(content: content) {
            HStack(spacing: 4) {
                Image(systemName: symbol)
                Text(name)
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold))
            }.fixedSize()
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help(name)
    }

    @ViewBuilder private var status: some View {
        switch app.phase {
        case .idle: EmptyView()
        case .approval(let request):
            VStack(alignment: .leading, spacing: 10) {
                Label(request.title, systemImage: "hand.raised.fill").foregroundStyle(Color.sun)
                    .font(.system(size: 13, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
                result(request.detail)
                HStack {
                    Button("Cancel") { app.stop() }.buttonStyle(.plain)
                    Spacer()
                    Button(request.button) { app.runner.approve(request) }.id(request.id).buttonStyle(
                        Primary(compact: true))
                }
            }.padding(12).background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 13))
                .padding(.horizontal, 12).padding(.bottom, 11)
        case .running(let title):
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text(title).foregroundStyle(Color.sky).lineLimit(2)
            }.padding(.horizontal, 19).padding(.bottom, 11)
        case .paused:
            HStack {
                Text("Paused for you").foregroundStyle(.secondary)
                Spacer()
                Button("Edit request") { app.restoreDraft() }.buttonStyle(Primary(compact: true))
            }.padding(.horizontal, 18).padding(.bottom, 10)
        case .done(let message):
            HStack(alignment: .top, spacing: 8) {
                result(message)
                PanelButton(icon: "doc.on.doc", hint: "Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(message, forType: .string)
                }
            }.padding(.leading, 19).padding(.trailing, 11).padding(.bottom, 10)
        case .failed(let issue):
            HStack {
                result(issue).foregroundStyle(Color.sun)
                PanelButton(icon: "arrow.clockwise", hint: "Edit request") { app.restoreDraft() }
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
        override func mouseDown(with event: NSEvent) {
            guard let panel = window as? Deck else { return }
            panel.performDrag(with: event)
            panel.didDrop()
        }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
    }
}
