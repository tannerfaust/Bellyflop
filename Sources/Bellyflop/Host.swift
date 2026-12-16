import AppKit
import Carbon.HIToolbox
import Flight
import SwiftUI

final class Deck: NSPanel {
    var didDrop: () -> Void = {}
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 508, height: 100),
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView], backing: .buffered,
            defer: false)
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isMovable = true
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        title = "Bellyflop Command Bar"
        animationBehavior = .none
    }
}

@MainActor final class Hotkey {
    private var current: EventHotKeyRef?
    private var handler: EventHandlerRef?
    var action: () -> Void = {}

    init() {
        var type = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, _, data in
                guard let data else { return OSStatus(eventNotHandledErr) }
                let owner = Unmanaged<Hotkey>.fromOpaque(data).takeUnretainedValue()
                MainActor.assumeIsolated { owner.action() }
                return noErr
            }, 1, &type, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }
    func bind(_ choice: Shortcut) -> Bool {
        if let current {
            UnregisterEventHotKey(current)
            self.current = nil
        }
        let code: Int
        let modifiers: Int
        switch choice {
        case .controlOption:
            code = kVK_Space
            modifiers = controlKey | optionKey
        case .commandShift:
            code = kVK_Space
            modifiers = cmdKey | shiftKey
        case .controlShift:
            code = kVK_Space
            modifiers = controlKey | shiftKey
        case .control:
            code = kVK_Space
            modifiers = controlKey
        case .optionB:
            code = kVK_ANSI_B
            modifiers = optionKey
        case .controlOptionB:
            code = kVK_ANSI_B
            modifiers = controlKey | optionKey
        }
        let id = EventHotKeyID(signature: 0x4246_4C50, id: 1)
        return handler != nil
            && RegisterEventHotKey(
                UInt32(code), UInt32(modifiers), id, GetApplicationEventTarget(), 0, &current) == noErr
    }
    func remove() {
        if let current { UnregisterEventHotKey(current) }
        if let handler { RemoveEventHandler(handler) }
    }
}

/// Use the layout's letter on Latin keyboards. When the input source
/// supplies a non-Latin character, preserve the familiar physical shortcut.
enum BarShortcut: Equatable {
    case escape, live, voice, settings, close, editSuggestion

    static func resolve(_ code: UInt16, _ characters: String?, _ flags: NSEvent.ModifierFlags) -> Self? {
        if code == kVK_Escape { return .escape }
        let modifiers = flags.intersection([.command, .control, .option, .shift, .function])
        guard modifiers == .command || modifiers == [.command, .shift] else { return nil }
        if modifiers == .command && (code == kVK_Return || code == kVK_ANSI_KeypadEnter) {
            return .editSuggestion
        }
        var key = characters?.lowercased() ?? ""
        if key.isEmpty || !key.utf8.allSatisfy({ $0 < 128 }) {
            switch Int(code) {
            case kVK_ANSI_D: key = "d"
            case kVK_ANSI_Comma: key = ","
            case kVK_ANSI_W: key = "w"
            default: return nil
            }
        }
        if modifiers.contains(.shift) { return key == "d" ? .live : nil }
        switch key {
        case "d": return .voice
        case ",": return .settings
        case "w": return .close
        default: return nil
        }
    }
}

@MainActor final class Host: NSObject, NSApplicationDelegate {
    let state = AppModel(preview: CommandLine.arguments.contains("--smoke-test"))
    let panel = Deck()
    let hotkey = Hotkey()
    var settings: NSWindow?
    private var item: NSStatusItem?
    private var localEvents: Any?
    private var lastScreen: NSScreen?

    func applicationDidFinishLaunching(_ notification: Notification) {
        installMenus()
        state.openSettings = { [weak self] in self?.showSettings($0) }
        state.openPanel = { [weak self] in self?.showPanel() }
        state.hidePanel = { [weak self] in self?.dismiss() }
        state.bindHotkey = { [weak self] in self?.register() }
        state.position = { [weak self] in self?.position() }
        state.focus = { [weak self] in self?.focus() }
        state.hasMarkedText = { [weak self] in
            (self?.panel.firstResponder as? NSTextView)?.hasMarkedText() == true
        }
        state.activityChanged = { [weak self] in self?.updateStatus() }
        state.resize = { [weak self] height in self?.resize(height) }
        state.runner.yieldFocus = { [weak self] in self?.releaseFocus() }
        let view = NSHostingView(
            rootView: PanelView(app: state) { [weak panel] in
                guard let panel, panel.isKeyWindow else { return nil }
                return panel.firstResponder
            })
        view.sizingOptions = []
        panel.contentView = view
        panel.didDrop = { [weak self] in self?.snap() }
        hotkey.action = { [weak self] in self?.toggle() }
        for name in [NSControl.textDidChangeNotification, NSControl.textDidEndEditingNotification] {
            NotificationCenter.default.addObserver(
                self, selector: #selector(commandTextChanged), name: name, object: nil)
        }
        register()
        localEvents = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.panel.isVisible else { return event }
            guard
                let action = BarShortcut.resolve(
                    event.keyCode, event.charactersIgnoringModifiers, event.modifierFlags)
            else { return event }
            guard !event.isARepeat else { return nil }
            switch action {
            case .editSuggestion:
                // A stale shortcut must never fall through to the field's Return action.
                guard self.panel.isKeyWindow, event.window === self.panel,
                    self.state.live == nil, !self.state.confirmingLive
                else { return event }
                if let edit = self.state.offeredEdit, !edit.undo {
                    self.state.applyEdit(edit)
                }
            case .escape: self.state.escape()
            case .live: self.state.toggleLive()
            case .voice: self.state.toggleVoice()
            case .settings: self.showSettings(.start)
            case .close: self.dismiss()
            }
            return nil
        }
        NotificationCenter.default.addObserver(
            self, selector: #selector(screenChange),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(sleeping),
            name: NSWorkspace.screensDidSleepNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(sleeping),
            name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
        if CommandLine.arguments.contains("--smoke-test") {
            smokeTest()
            return
        }
        if CommandLine.arguments.contains("--access") {
            showSettings(.access)
        } else if !state.hotkeyIssue.isEmpty {
            showSettings(.start)
        } else {
            showPanel()
        }
    }

    @objc private func commandTextChanged(_ note: Notification) {
        guard let field = note.object as? NSTextField, field.window === panel else { return }
        let marked = note.name != NSControl.textDidEndEditingNotification && state.hasMarkedText()
        guard state.composing != marked else { return }
        state.composing = marked
        if !marked && note.name == NSControl.textDidChangeNotification { state.requestPreview() }
    }

    func applicationWillTerminate(_ notification: Notification) {
        dismiss()
        hotkey.remove()
        if let localEvents { NSEvent.removeMonitor(localEvents) }
        state.cancelInstall()
        state.inference.runtime.stop()
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    // App launchers and Accessibility clients can activate a visible command
    // panel's process. Keep the last external app in front, just as a click
    // on the nonactivating panel does. Never redirect a running task.
    private var panelOrigin: NSRunningApplication?
    @objc private func activationChanged(_ note: Notification) {
        guard panel.isVisible, settings?.isVisible != true,
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
            NSWorkspace.shared.frontmostApplication == app
        else { return }
        if app.processIdentifier != getpid() {
            panelOrigin = app
        } else if !state.phase.active, let origin = panelOrigin, !origin.isTerminated {
            origin.activate()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if settings?.isVisible != true { toggle() }
        return false
    }
    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? { actions() }

    private func register() {
        state.hotkeyIssue =
            hotkey.bind(state.preferences.shortcut) ? "" : "Shortcut unavailable. Choose another in Controls."
        updateStatus()
    }
    @objc func endPractice() {
        state.micCheck?.cancel()
        NotificationCenter.default.post(name: Notification.Name("BellyflopStopPractice"), object: nil)
    }
    @objc func sleeping() { dismiss() }
    @objc func screenChange() {
        if state.live != nil { state.stop() }
        lastScreen = nil
        position()
    }
    @objc func toggle() {
        // A field click can leave the bar visible but no longer accepting keys.
        // Bring it back in one shortcut without resetting an unfinished draft.
        if panel.isVisible && panel.isKeyWindow { dismiss() } else { showPanel() }
    }
    @objc func controls() { showSettings(.start) }
    @objc func showLive() {
        if !panel.isVisible { showPanel() }
        state.toggleLive()
    }
    @objc func newSession() {
        state.reset()
        showPanel()
    }
    @objc func stop() {
        endPractice()
        state.stop()
    }
    @objc func clear() { state.desktop.clear() }
    @objc func issue() {
        NSWorkspace.shared.open(URL(string: "https://github.com/tannerfaust/Bellyflop/issues/new")!)
    }
    @objc func menuClick() {
        if NSApp.currentEvent?.type == .rightMouseUp, let button = item?.button {
            actions().popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height + 3), in: button)
        } else {
            toggle()
        }
    }
    private func actions() -> NSMenu {
        let menu = NSMenu()
        for (title, action) in [
            ("Show or hide bar", #selector(toggle)), ("Live session", #selector(showLive)),
            ("Stop", #selector(stop)),
            ("Clear drawings", #selector(clear)), ("New session", #selector(newSession)),
            ("Settings…", #selector(controls)), ("Report an issue…", #selector(issue)),
        ] {
            let entry = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            entry.target = self
        }
        menu.addItem(.separator())
        menu.addItem(
            withTitle: "Quit Bellyflop", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        return menu
    }
    private func installMenus() {
        let menu = NSMenu()
        let appMenu = menu.addItem(withTitle: "Bellyflop", action: nil, keyEquivalent: "")
        appMenu.submenu = actions()
        appMenu.submenu?.item(withTitle: "Settings…")?.keyEquivalent = ","
        let edit = NSMenu(title: "Edit")
        for (label, sel, key) in [
            ("Undo", "undo:", "z"), ("Redo", "redo:", "Z"), ("Cut", "cut:", "x"),
            ("Copy", "copy:", "c"), ("Paste", "paste:", "v"), ("Select All", "selectAll:", "a"),
        ] {
            edit.addItem(withTitle: label, action: Selector(sel), keyEquivalent: key)
        }
        menu.addItem(withTitle: "Edit", action: nil, keyEquivalent: "").submenu = edit
        let window = NSMenu(title: "Window")
        window.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        menu.addItem(withTitle: "Window", action: nil, keyEquivalent: "").submenu = window
        NSApp.mainMenu = menu
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item?.button {
            button.target = self
            button.action = #selector(menuClick)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        updateStatus()
    }

    private func updateStatus() {
        guard let button = item?.button else { return }
        let active = state.phase.active || state.listening
        let symbol =
            state.live != nil
            ? "waveform.circle.fill"
            : state.listening ? "waveform" : active ? "stop.circle.fill" : "water.waves"
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Bellyflop")
        let shortcut = state.registeredShortcut.map { "  " + $0 } ?? " · Click to open"
        button.toolTip = "Bellyflop" + shortcut + " · Right-click for settings"
    }

    func showSettings(_ page: Page) {
        state.keepDraftForSettings()
        dismiss()
        state.page = page
        if settings == nil {
            let win = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 816, height: 645),
                styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                backing: .buffered, defer: false)
            win.titleVisibility = .hidden
            win.titlebarAppearsTransparent = true
            win.isMovableByWindowBackground = true
            win.title = "Bellyflop"
            win.isReleasedWhenClosed = false
            win.minSize = NSSize(width: 730, height: 520)
            win.contentView = NSHostingView(rootView: PreferencesView(app: state))
            win.center()
            NotificationCenter.default.addObserver(
                self, selector: #selector(endPractice),
                name: NSWindow.willCloseNotification, object: win)
            settings = win
        }
        NSApp.activate(ignoringOtherApps: true)
        settings?.makeKeyAndOrderFront(nil)
    }
    func showPanel() {
        endPractice()
        state.desktop.panelOrigin = { [weak self] in
            guard let self, panel.isVisible, settings?.isVisible != true,
                let origin = panelOrigin, !origin.isTerminated
            else { return nil }
            return origin
        }
        if case .done = state.phase, state.runner.inputStarted, state.live == nil, !state.listening {
            state.runner.stop()
        }
        settings?.orderOut(nil)
        if NSApp.isActive { NSApp.deactivate() }
        let center = NSWorkspace.shared.notificationCenter
        center.removeObserver(self, name: NSWorkspace.didActivateApplicationNotification, object: nil)
        center.addObserver(
            self, selector: #selector(activationChanged(_:)),
            name: NSWorkspace.didActivateApplicationNotification, object: nil)
        if let origin = NSWorkspace.shared.frontmostApplication, origin.processIdentifier != getpid() {
            panelOrigin = origin
        }
        lastScreen = mouseScreen
        position()
        panel.orderFrontRegardless()
        focus()
    }
    func focus() {
        guard panel.isVisible else { return }
        panel.makeKey()
        state.focusID += 1
    }
    func releaseFocus() {
        guard panel.isKeyWindow else { return }
        panel.orderOut(nil)
        panel.orderFrontRegardless()
    }
    func dismiss() {
        endPractice()
        state.stop()
        state.desktop.clear()
        panelOrigin = nil
        panel.orderOut(nil)
    }
    private func resize(_ height: CGFloat) {
        guard height.isFinite, height > 50 else { return }
        panel.setContentSize(NSSize(width: 508, height: ceil(height)))
        position()
        panel.invalidateShadow()
    }
    private var mouseScreen: NSScreen? {
        NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
    }
    private func snap() {
        guard let screen = panel.screen ?? mouseScreen else { return }
        lastScreen = screen
        let rect = screen.visibleFrame
        let travel = max(0, rect.width - panel.frame.width - 32)
        let offset = panel.frame.midX - rect.midX
        state.preferences.dock =
            abs(offset) <= travel / 4 || travel == 0 ? .center : offset < 0 ? .left : .right
        position()
    }
    private func position() {
        guard let screen = lastScreen ?? mouseScreen else { return }
        let rect = screen.visibleFrame
        let x: CGFloat
        switch state.preferences.dock {
        case .center: x = (rect.midX - panel.frame.width / 2).rounded()
        case .left: x = rect.minX + 16
        case .right: x = rect.maxX - panel.frame.width - 16
        }
        panel.setFrameTopLeftPoint(NSPoint(x: x, y: rect.maxY - 12))
    }
}
