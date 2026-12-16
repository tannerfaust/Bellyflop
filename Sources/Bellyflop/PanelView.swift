import Accessibility
import Flight
import SwiftUI

struct PanelView: View {
    @Bindable var app: AppModel
    @FocusState private var editing: UUID?
    @Environment(\.colorScheme) private var scheme
    @Environment(\.displayScale) private var scale
    @Environment(\.colorSchemeContrast) private var contrast
    var commandResponder: () -> NSResponder? = { nil }
    private func commandEditor() -> NSTextView? { commandResponder() as? NSTextView }
    private var stroke: Color { scheme.strong.opacity(contrast == .increased ? 0.46 : 0.145) }
    private var surface: RoundedRectangle { RoundedRectangle(cornerRadius: 19, style: .continuous) }
    private var canSubmit: Bool { app.canSubmitDraft }
    private var busy: Bool { app.phase.active || app.phase == .paused || app.live != nil }

    // AppKit can restore the visible text without calling SwiftUI's binding setter.
    // Only accept Undo/Redo from the current command editor and its own manager.
    private func restoredText(_ notification: Notification, id: UUID) {
        guard id == app.draftID, let editor = commandEditor(), editor.isFieldEditor,
            let field = editor.delegate as? NSTextField, field.currentEditor() === editor,
            ownsEditor(editor),
            let manager = notification.object as? UndoManager, editor.undoManager === manager,
            !editor.hasMarkedText(), !app.composing, !editor.string.utf8.elementsEqual(app.fieldText.utf8)
        else { return }
        // Let the field publish through its normal editing path. A direct
        // programmatic binding write here clears AppKit's Redo stack.
        app.restoringField(editor.string)
        editor.didChangeText()
    }

    // Resolve only the single editable field within this panel. During Return
    // AppKit can give the panel first responder before SwiftUI calls onSubmit.
    private func onlyField(in window: NSWindow) -> NSTextField? {
        guard let root = window.contentView else { return nil }
        func fields(_ view: NSView) -> [NSTextField] {
            guard view.window === window, !view.isHidden else { return [] }
            if let field = view as? NSTextField { return field.isEditable ? [field] : [] }
            return view.subviews.flatMap { fields($0) }
        }
        let candidates = fields(root)
        return candidates.count == 1 ? candidates.first : nil
    }

    private func ownsEditor(_ editor: NSTextView) -> Bool {
        guard let window = editor.window, window.firstResponder === editor else { return false }
        return onlyField(in: window)?.currentEditor() === editor
    }

    private func matchesField(_ id: UUID) -> Bool {
        guard id == app.draftID else { return false }
        let visible: String
        switch commandResponder() {
        case let editor as NSTextView:
            guard ownsEditor(editor), !editor.hasMarkedText() else { return false }
            visible = editor.string
        case let window as NSWindow:
            guard window.firstResponder === window, let field = onlyField(in: window),
                field.currentEditor() == nil
            else { return false }
            visible = field.stringValue
        default:
            return false
        }
        guard !visible.utf8.elementsEqual(app.fieldText.utf8) else { return true }
        app.reconcileField(visible)
        return false
    }

    // Focus the new field before the next key arrives. Reusing the old
    // editor would let native Undo bring the original command back.
    private func editText(_ request: Approval, from owner: NSTextField?) {
        guard let owner, let editor = commandEditor(), owner.currentEditor() === editor,
            let window = owner.window, ownsEditor(editor), !editor.hasMarkedText(),
            editor.string.isEmpty, app.canEditTyping(request)
        else { return }
        app.editTyping(request)
        let id = app.draftID
        window.contentView?.layoutSubtreeIfNeeded()
        guard id == app.draftID, app.textOnlyEditor, commandResponder() === window,
            window.firstResponder === window, let field = onlyField(in: window), field !== owner,
            field.stringValue.utf8.elementsEqual(app.fieldText.utf8), field.isEnabled,
            !app.composing, window.makeFirstResponder(field),
            let fresh = commandEditor(), field.currentEditor() === fresh, !fresh.hasMarkedText(),
            id == app.draftID, fresh.string.utf8.elementsEqual(app.fieldText.utf8)
        else { return }
        fresh.setSelectedRange(NSRange(location: 0, length: fresh.string.utf16.count))
    }

    private var placeholder: String {
        if app.textOnlyEditor { return "Text to type…" }
        if let live = app.live { return live.acceptsVoice ? "Speak or type…" : "Type a request…" }
        return busy ? "Change direction…" : "Ask Bellyflop…"
    }

    private func commandField(_ editor: UUID) -> some View {
        TextField(
            "",
            text: Binding(
                get: { editor == app.draftID ? app.fieldText : "" },
                set: { text in
                    guard editor == app.draftID else { return }
                    // The binding can run before the Undo/Redo notification.
                    let manager = commandEditor()?.undoManager
                    app.editField(text, restoring: manager?.isUndoing == true || manager?.isRedoing == true)
                }
            )
        )
        .font(.system(size: 16, weight: .regular)).textFieldStyle(.plain)
        .background(alignment: .leading) {
            if app.fieldText.isEmpty {
                Text(placeholder)
                    .font(.system(size: 16)).foregroundStyle(scheme.detail)
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
        }
        .focused($editing, equals: editor).onSubmit {
            if matchesField(editor) { app.submitDraft() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSUndoManagerDidUndoChange)) {
            restoredText($0, id: editor)
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSUndoManagerDidRedoChange)) {
            restoredText($0, id: editor)
        }
        .accessibilityLabel(app.textOnlyEditor ? "Text to type" : "Command")
        .id(editor)
    }

    var body: some View {
        let editor = app.draftID
        VStack(alignment: .leading, spacing: 0) {
            let hint = app.draftHint
            HStack(spacing: 12) {
                Dive().frame(width: 28, height: 28).overlay(Grip().frame(width: 32, height: 32)).help(
                    "Drag to a top corner or the center")
                if app.textOnlyEditor {
                    Text("Type:").font(.system(size: 16, weight: .medium)).foregroundStyle(scheme.detail)
                }
                commandField(editor)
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
                        if matchesField(editor) { app.submit() }
                    } label: {
                        Image(systemName: "arrow.up").font(.system(size: 15, weight: .bold)).foregroundStyle(
                            canSubmit ? scheme.reversed : scheme.detail.opacity(0.64)
                        )
                        .frame(width: 30, height: 30).background(
                            canSubmit ? scheme.strong : scheme.strong.opacity(0.07), in: Circle())
                    }.buttonStyle(.plain).disabled(!canSubmit).accessibilityLabel("Send")
                        .accessibilityHint(
                            hint?.recovery == .models
                                ? "Shows built-in commands without sending your request." : "")
                }
            }
            .padding(.horizontal, 16).padding(.top, 13).padding(.bottom, 12)
            .onChange(of: app.editAnnouncement ?? hint?.checkAnnouncement) { _, message in
                guard !app.previewing, let message, NSWorkspace.shared.isVoiceOverEnabled
                else { return }
                AccessibilityNotification.Announcement(message).post()
            }
            if app.ordinaryBar { suggestions(hint) }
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
                    if app.voiceIssue == AppModel.missingWhisper {
                        Button("Controls") { app.openSettings(.control) }.buttonStyle(.plain).fixedSize()
                    }
                    PanelButton(icon: "xmark", hint: "Dismiss message") { app.voiceIssue = "" }
                }.padding(.horizontal, 16).padding(.bottom, 8)
            }
            if app.showsPreviousResult { status }
            if !app.budgetNotice.isEmpty {
                Text(app.budgetNotice).font(.system(size: 11).monospacedDigit()).foregroundStyle(scheme.detail)
                    .padding(.horizontal, 18).padding(.bottom, 7)
                    .accessibilityLabel("Session usage " + app.budgetNotice)
            }
            Rectangle().fill(stroke).frame(height: 1 / scale).padding(.horizontal, 15)
            HStack(spacing: 12) {
                if app.live != nil || app.confirmingLive {
                    Label(app.preferences.liveSettings.mode.title, systemImage: "cursorarrow")
                    Label("Vision", systemImage: "display")
                    Spacer()
                    Button(app.preferences.liveEngine == .google ? "Gemini 4 Live" : "Gemma 4 E2B") {
                        app.openSettings(.live)
                    }
                    .buttonStyle(.plain).help("Stop and open Live settings")
                } else {
                    panelMenu(app.preferences.mode.title, symbol: "cursorarrow") {
                        ForEach(Mode.allCases, id: \.self) { mode in
                            let description =
                                switch mode {
                                case .guide: "Explain only"
                                case .review: "Ask before edits"
                                case .assist: "Faster navigation"
                                case .fullAccess: "Run actions without asking"
                                }
                            Button(mode.title + " · " + description) {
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
                    let link = app.barModelLink(hint)
                    let correcting = hint?.checker != nil && !app.ordinaryBar
                    let search = hint?.findChecker != nil
                    let content = search ? "search" : "draft text"
                    let disclosure = search ? "Can see search before review" : "Return may send your draft"
                    let settings = busy ? "Stop and open Classifier settings." : "Open Classifier settings."
                    let details =
                        hint?.checker.map {
                            "\($0) can receive your \(content), app name, rules and proposed action before review. "
                                + settings
                        } ?? (link.classifier ? settings : "Models and routing")
                    Button {
                        app.showModels(classifier: link.classifier)
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: link.remote ? "network" : "desktopcomputer")
                            VStack(alignment: .trailing, spacing: 0) {
                                Text(verbatim: link.label)
                                    .lineLimit(link.remote && !correcting ? 2 : 1).truncationMode(.middle)
                                    .multilineTextAlignment(.trailing)
                                if correcting { Text(disclosure) }
                            }
                        }.foregroundStyle(link.remote ? scheme.notice : scheme.detail)
                    }.buttonStyle(.plain)
                        .accessibilityLabel(link.label)
                        .accessibilityHint(details).help(details)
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
        .onChange(of: app.focusID, initial: true) { _, _ in
            editing = editor
            app.refreshBarHint()
        }
        .onChange(of: editor) { _, current in editing = current }
        .onChange(of: app.ordinaryBar) { _, ready in
            if ready { app.refreshBarHint() }
        }
        .onChange(of: app.findReview?.id) { _, _ in
            guard !app.previewing, let review = app.findReview, NSWorkspace.shared.isVoiceOverEnabled
            else { return }
            AccessibilityNotification.Announcement(review.announcement).post()
        }
        .onChange(of: app.live != nil && app.phase == .paused) { _, interrupted in
            if interrupted {
                AccessibilityNotification.Announcement("Step interrupted. Screen still on. Stop ends Live.")
                    .post()
            }
        }
    }

    @ViewBuilder private func suggestions(_ hint: BarHint?) -> some View {
        let choices = app.builtIns
        let alternative = app.localAlternative != nil
        if !app.draft.isEmpty && (choices.isEmpty || alternative) {
            HStack(spacing: 10) {
                if app.textOnlyEditor {
                    let editor = app.draftID
                    Button("Show command") { if matchesField(editor) { app.showCommand(editor) } }
                        .buttonStyle(.plain).fontWeight(.medium).foregroundStyle(scheme.strong)
                        .fixedSize().disabled(app.composing)
                        .help("Edit the whole command, including Type")
                }
                if let edit = app.offeredEdit { editButton(edit) }
                if let hint {
                    Text(verbatim: hint.text)
                        .lineLimit(alternative ? 3 : 2).truncationMode(.middle).help(hint.text)
                        .fixedSize(horizontal: false, vertical: true)
                    if let recovery = hint.recovery, recovery != .models { recoveryButton(recovery) }
                }
                Spacer(minLength: 0)
            }
            .font(.system(size: 12)).foregroundStyle(scheme.detail)
            .frame(minHeight: 25).padding(.horizontal, 16).padding(.bottom, 8)
        }
        if !choices.isEmpty, let hint {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 10) {
                    if let undo = app.offeredEdit, undo.undo {
                        editButton(undo)
                    }
                    if alternative || (app.offeredEdit == nil && hint.recovery == nil),
                        let type = choices.first(where: { $0.starter == .type }),
                        let find = choices.first(where: { $0.starter == .find }),
                        find.text == AppModel.Starter.find.draft,
                        let editor = commandEditor(), editor.isFieldEditor,
                        let field = editor.delegate as? NSTextField, let window = editor.window
                    {
                        SelectionActions(
                            app: app, type: type, find: find, current: commandEditor, editor: editor,
                            field: field, window: window
                        )
                        .id(type.id)
                    } else if !alternative {
                        Text(verbatim: hint.text).foregroundStyle(scheme.detail)
                    }
                    Spacer(minLength: 0)
                    if !alternative, let recovery = hint.recovery, recovery != .models {
                        recoveryButton(recovery)
                    }
                }
                commandRow(choices)
            }
            .font(.system(size: 12)).padding(.horizontal, 16).padding(.bottom, 10)
        } else if app.draft.isEmpty, app.phase == .idle {
            HStack(spacing: 14) {
                if app.preferences.mode == .guide {
                    Text("Guide only explains.")
                    Button("Switch to Review to control apps") { app.preferences.mode = .review }
                        .buttonStyle(.plain).fontWeight(.semibold).foregroundStyle(scheme.strong)
                } else {
                    ForEach(AppModel.Starter.initial, id: \.self) { starter in
                        Button {
                            app.prepare(starter)
                        } label: {
                            Label(starter.rawValue, systemImage: starter.icon)
                        }.buttonStyle(.plain).help("Prepare a command for you to review")
                    }
                }
                Spacer(minLength: 0)
                Button(app.registeredShortcut ?? "Fix shortcut") {
                    app.openSettings(.control)
                }.font(.system(size: 11)).buttonStyle(.plain).help("Change the command bar shortcut")
            }
            .font(.system(size: 12, weight: .medium)).foregroundStyle(scheme.detail)
            .padding(.horizontal, 18).padding(.bottom, 12)
        }
    }

    private func commandRow(_ choices: [DraftEdit]) -> some View {
        let compact = choices.count > 4
        return HStack(spacing: 4) {
            ForEach(choices) { choice in
                let title = choice.starter?.rawValue ?? choice.text
                let number = String(choice.shortcut)
                let guide = app.preferences.mode == .guide
                if (guide ? choice.shortcut == 2 : choice.shortcut == 7) && app.preferences.sight == .off {
                    Text("Read & Point off")
                        .font(.system(size: 11)).foregroundStyle(scheme.detail).frame(width: guide ? 110 : 123)
                        .help("Choose Text or Vision to read or point to labels.")
                }
                Button {
                    app.applyEdit(choice)
                } label: {
                    HStack(spacing: 3) {
                        Text(verbatim: compact ? (choice.starter?.shortTitle ?? title) : title)
                            .fontWeight(.medium)
                        Text("⌘" + number).font(.system(size: 10.5)).foregroundStyle(scheme.detail)
                    }.padding(.horizontal, compact ? 5 : 10).frame(height: 26).fixedSize()
                        .background(scheme.strong.opacity(0.06), in: RoundedRectangle(cornerRadius: 7))
                }
                .buttonStyle(.plain)
                .help(title + " (⌘" + number + ")")
                .keyboardShortcut(KeyEquivalent(Character(number)), modifiers: .command)
                .accessibilityLabel(title)
                .accessibilityHint(
                    "Command \(number) fills the bar without sending. Command zero restores your request.")
            }
        }
    }

    private func editButton(_ edit: DraftEdit) -> some View {
        let verb = app.localAlternative == nil ? "Edit" : "Use"
        let label = edit.undo ? "Undo" : "\(verb) “\(edit.text)”"
        let restore = edit.undo && (edit.starter != nil || app.needsSetup(app.preferences.planner))
        return Button {
            app.applyEdit(edit)
        } label: {
            HStack(spacing: 7) {
                Text(verbatim: label).lineLimit(1).truncationMode(.middle)
                    .fontWeight(.semibold).foregroundStyle(scheme.strong)
                if restore {
                    Text("⌘0").font(.system(size: 11, weight: .medium)).fixedSize()
                } else if !edit.undo {
                    Text("⌘↩").font(.system(size: 11, weight: .medium)).fixedSize()
                }
            }.padding(.horizontal, 9).frame(height: 25)
                .background(scheme.strong.opacity(0.07), in: RoundedRectangle(cornerRadius: 7))
        }
        .buttonStyle(.plain).id(edit.id)
        .keyboardShortcut(restore ? KeyboardShortcut("0", modifiers: .command) : nil)
        .accessibilityLabel(edit.undo ? "Restore original draft" : label)
        .accessibilityHint(
            edit.undo
                ? (restore ? "Command zero restores your draft." : "Restores your draft without sending.")
                : "Fills the bar without sending. Return submits it."
        )
        .help(edit.undo ? "Restore your original request" : "Edit “\(edit.text)” without sending it (⌘↩)")
    }

    private func recoveryButton(_ recovery: BarHint.Recovery) -> some View {
        Button(recovery.rawValue) { app.recover(recovery) }
            .font(.system(size: 12, weight: .semibold)).buttonStyle(.plain)
            .foregroundStyle(scheme.strong).fixedSize()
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
            let find = app.findReview
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label(request.title, systemImage: "hand.raised.fill").foregroundStyle(scheme.notice)
                        .font(.system(size: 13, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
                    if let find {
                        Spacer()
                        Text(find.position).font(.callout).foregroundStyle(scheme.detail).fixedSize()
                    }
                }
                result(app.approvalDetail(request))
                if request.kind == .budget {
                    Text(
                        app.live == nil
                            ? "Return to continue  ·  ⌘D to continue with voice"
                            : "Live sharing continues. Return to continue review or Stop to end sharing."
                    ).font(.callout).foregroundStyle(scheme.detail)
                }
                HStack {
                    Button(app.live == nil ? "Cancel" : "Stop Live") { app.stop() }.buttonStyle(.plain)
                    if app.canEditTyping(request) {
                        let owner = commandEditor()?.delegate as? NSTextField
                        Button { [weak owner] in
                            editText(request, from: owner)
                        } label: {
                            Text("Edit text").fontWeight(.medium).padding(.horizontal, 8)
                                .frame(height: 28).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint(
                            "Withdraws this step and puts the exact text back in the command bar.")
                    }
                    Spacer()
                    Button(find?.button ?? request.button) { app.runner.approve(request) }.id(request.id)
                        .buttonStyle(Primary(compact: true))
                        .accessibilityHint(find == nil ? "" : "Allows only this step.")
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
                Text(
                    app.live != nil
                        ? "Step interrupted · Screen still on"
                        : app.runner.inputStarted ? "Check the app before retrying." : "Paused for you"
                )
                .foregroundStyle(scheme.detail)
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
                    if app.runner.inputStarted && app.live == nil && message == "Typed the requested text." {
                        Text("Check the field before continuing.").font(.caption).foregroundStyle(scheme.detail)
                    }
                }
                PanelButton(icon: "doc.on.doc", hint: "Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(message, forType: .string)
                }
            }.padding(.leading, 19).padding(.trailing, 11).padding(.bottom, 10)
        case .failed(let issue):
            let hint = app.failureHint
            HStack {
                result(hint?.text ?? issue).foregroundStyle(scheme.notice)
                if app.live != nil {
                    PanelButton(icon: "xmark", hint: "Dismiss") { app.runner.stop() }
                } else {
                    VStack(alignment: .trailing, spacing: 8) {
                        if let recovery = hint?.recovery,
                            recovery != .models || !app.needsSetup(app.preferences.planner)
                        {
                            recoveryButton(recovery)
                        }
                        Button("Edit request") { app.restoreDraft() }
                            .buttonStyle(.plain).font(.callout.weight(.medium)).fixedSize()
                    }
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

/// Selection is optional. Bind only to this menu's field editor, never to the
/// general pasteboard or another window. No selected words are kept in state.
private struct SelectionActions: View {
    @Environment(\.colorScheme) private var scheme
    let app: AppModel
    let type: DraftEdit
    let find: DraftEdit
    let current: () -> NSTextView?
    let editor: NSTextView
    let field: NSTextField
    let window: NSWindow
    private struct Pick {
        let id = UUID()
        let range: NSRange
    }
    @State private var pick: Pick?

    private var active: Bool {
        current() === editor && window.firstResponder === editor && field.currentEditor() === editor
            && editor.window === window && !editor.hasMarkedText() && !app.composing
            && editor.selectedRanges.count == 1 && editor.string.utf8.elementsEqual(app.draft.utf8)
    }

    var body: some View {
        HStack(spacing: 8) {
            if let pick {
                action("Type", type, pick)
                action("Find", find, pick)
                Text("Fills the bar only.").foregroundStyle(scheme.detail)
            } else {
                Text("Nothing sent. Select words to reuse them in Type or Find.").foregroundStyle(scheme.detail)
            }
        }
        // Retained accessibility actions must still belong to the same selection.
        .id(pick?.id)
        .frame(minHeight: 25)
        .onReceive(
            NotificationCenter.default.publisher(for: NSTextView.didChangeSelectionNotification, object: editor)
        ) { _ in
            let range = editor.selectedRange()
            pick = active && app.selectedArgument(range) != nil ? Pick(range: range) : nil
        }
        .onReceive(
            NotificationCenter.default.publisher(for: NSControl.textDidEndEditingNotification, object: field)
        ) { _ in pick = nil }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification, object: window))
        { _ in pick = nil }
    }

    private func action(_ title: String, _ edit: DraftEdit, _ value: Pick) -> some View {
        let number = String(edit.shortcut)
        return Button {
            guard pick?.id == value.id, active, editor.selectedRange() == value.range else { return }
            app.applyEdit(edit, selection: value.range)
        } label: {
            HStack(spacing: 4) {
                Text(title + " selection").fontWeight(.medium)
                Text("⌥⌘" + number).font(.system(size: 10.5)).foregroundStyle(scheme.detail)
            }.padding(.horizontal, 8).frame(height: 25).fixedSize()
                .overlay(RoundedRectangle(cornerRadius: 7).stroke(.primary.opacity(0.2)))
        }
        .buttonStyle(.plain)
        .keyboardShortcut(KeyEquivalent(Character(number)), modifiers: [.command, .option])
        .accessibilityLabel(title + " selected text")
        .accessibilityHint(
            "Option Command \(number) fills the bar without sending. Command zero restores your request.")
    }
}
