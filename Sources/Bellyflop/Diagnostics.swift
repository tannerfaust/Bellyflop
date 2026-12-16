import AppKit
import Flight
import Providers
import SwiftUI

@MainActor enum Diagnostics {
    static func checkLocal() async {
        let config = Route()
        let runtime = Runtime()
        do {
            let client = try await config.client(runtime)
            let frame = Flight.Observation(
                app: "Sample", pid: 0, displayID: 0, text: "[120,250] Edit\n[755,820] Export")
            let request = try Planner.request(
                goal: "Show me where the Export button is. Use a pointer.",
                preferences: "", scene: frame, history: [], guide: true)
            let answer = try await client.complete(
                model: config.model, system: request.system, prompt: request.prompt,
                schema: request.schema, maxTokens: 1024)
            let action = try Planner.decode(answer.text)
            print("Local sample · \(action.summary)")
            guard case .mark(let mark) = action, mark.kind == .pointer, mark.start == Point(755, 820) else {
                throw FlightError.message("Target mismatch.")
            }
            print("Local pointer target verified.")
            let model = Inference(runtime: runtime)
            for vision in [false, true] {
                try await simulate(model, vision: vision)
            }
            runtime.stop()
            exit(0)
        } catch {
            print(error.localizedDescription)
            runtime.stop()
            exit(1)
        }
    }

    /// Render only synthetic app-owned views. No display capture or stored preferences.
    static func render(_ directory: URL) async {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            for page in Page.allCases {
                let app = AppModel(preview: true)
                app.page = page
                app.installed = false
                app.liveInstalled = true
                app.preferences.liveEngine = .local
                try await write(
                    PreferencesView(app: app), width: 816, height: 645,
                    url: directory.appending(path: page.rawValue + ".png"))
            }
            let dark = AppModel(preview: true)
            dark.installed = true
            dark.liveInstalled = true
            dark.preferences.voiceEngine = .whisper
            dark.speechInstalled = true
            dark.preferences.liveEngine = .local
            dark.modelList = [dark.preferences.planner.model]
            dark.modelsRoute = dark.preferences.planner
            try await write(
                PreferencesView(app: dark), width: 816, height: 645, url: directory.appending(path: "Dark.png"),
                dark: true)
            let hosted = AppModel(preview: true)
            hosted.preferences.planner = Route(.openAI)
            hosted.preferences.liveEngine = .google
            hosted.preferences.classifier = Route(.compatible)
            hosted.preferences.classifier.url = "https://review.example.org/v1"
            hosted.preferences.useClassifier = true
            try await write(
                PreferencesView(app: hosted), width: 730, height: 645,
                url: directory.appending(path: "StartHosted.png"))
            hosted.preferences.mode = .guide
            try await write(
                PreferencesView(app: hosted), width: 816, height: 645,
                url: directory.appending(path: "StartGuide.png"))
            for (name, phase) in [
                ("Bar", Phase.idle), ("BarLight", Phase.idle), ("Draft", Phase.idle),
                ("Offer", .idle), ("OfferLight", .idle), ("OfferSetupLight", .idle),
                ("Choices", .idle), ("ChoicesLight", .idle), ("ChoicesOffLight", .idle),
                ("SafariLight", .idle), ("AlternativesLight", .idle), ("Classifier", .idle),
                ("ShortcutLight", .idle),
                ("Accepted", .idle), ("TypeLight", .idle), ("GuideLight", .idle),
                ("PlannerLight", .idle), ("Hosted", .idle), ("AccessLight", .idle),
                ("NextLight", .done("323")), ("FailedLight", .failed("Choose a model in Settings → Models.")),
                ("LiveConsent", Phase.idle), ("LiveBar", Phase.idle),
                ("LivePlayback", Phase.idle), ("LivePlaybackLight", Phase.idle),
                ("LivePaused", Phase.paused), ("LivePausedLight", Phase.paused),
                ("LiveMuted", Phase.idle), ("LiveMutedWorking", Phase.idle),
                ("Review", .approval(Approval("Review · Notes", "Type “Lunch with Ada at noon”"))),
                ("EditTextLight", .idle),
                ("Answer", .done("Choose Format, then select Bold. You can also press ⌘B.")),
                ("Long", .done(String(repeating: "Go to the next page. ", count: 70))),
                ("Listening", .running("Reading the screen…")),
            ] {
                let app = AppModel(preview: true)
                app.phase = phase
                app.installed = !["OfferSetupLight", "FailedLight"].contains(name)
                if !name.hasSuffix("Light") { app.preferences.sight = .vision }
                switch name {
                case "Review": app.lastRequest = "Type Lunch with Ada at noon"
                case "EditTextLight":
                    app.editDraft("Type: Lunch with Ada at noon")
                    app.editingTypedText = true
                case "Choices", "ChoicesLight", "ChoicesOffLight":
                    app.installed = false
                    app.preferences.mode = .review
                    app.preferences.sight = name == "ChoicesOffLight" ? .off : .text
                    app.editDraft("Organise my notes by subject")
                case "SafariLight": app.editDraft("Bring up Safari")
                case "AlternativesLight":
                    app.installed = false
                    app.editDraft("Bring up Calendar")
                case "ShortcutLight": app.hotkeyIssue = "Shortcut unavailable."
                case "Classifier":
                    app.preferences.useClassifier = true
                    app.preferences.classifier = Route(.studio)
                    app.editDraft("Type hello")
                case "Draft": app.editDraft("Highlight the Export button")
                case "GuideLight":
                    app.preferences.mode = .guide
                    app.editDraft("Open Safari")
                case "TypeLight": app.prepare(.type)
                case "AccessLight": app.editDraft("Point to Save")
                case "PlannerLight": app.editDraft("Search for terms and conditions")
                case "FailedLight": app.lastRequest = "Explain this paragraph"
                case "Hosted":
                    app.preferences.planner = Route(.openAI)
                    app.editDraft("Move down a bit")
                case "Offer", "OfferLight", "OfferSetupLight", "NextLight", "Accepted":
                    app.editDraft("Move down a bit")
                default: break
                }
                await app.previewTask?.value
                if name.hasPrefix("Choices") || name == "AlternativesLight" {
                    _ = app.offerLocalEdit(for: Command.parse(app.draft))
                }
                if name == "Accepted", let edit = app.offeredEdit { app.applyEdit(edit) }
                if name == "LiveConsent" {
                    app.preferences.liveEngine = .local
                    app.confirmingLive = true
                }
                if name == "LiveBar" { app.live = LiveSession.sample() }
                if name.hasPrefix("LivePlayback") { app.live = LiveSession.sample(playback: true) }
                if name.hasPrefix("LiveMuted") {
                    app.live = LiveSession.sample(muted: true, working: name == "LiveMutedWorking")
                }
                if name.hasPrefix("LivePaused") { app.live = LiveSession.sample(muted: true) }
                if name == "Listening" {
                    app.volume = 0.72
                    app.listening = true
                    app.transcript = "Where is the export button?"
                }
                let view = PanelView(app: app)
                let height = NSHostingView(rootView: view).fittingSize.height.rounded(.up)
                try await write(
                    view, width: 508, height: height, url: directory.appending(path: name + ".png"),
                    dark: !name.hasSuffix("Light") && name != "Draft")
            }
            let selection = AppModel(preview: true)
            selection.installed = false
            selection.preferences.mode = .review
            selection.preferences.sight = .text
            weak var editor: NSTextView?
            try await write(
                PanelView(app: selection) { editor }, width: 508, height: 161,
                url: directory.appending(path: "SelectionLight.png")
            ) { window in
                guard let field = window.firstResponder as? NSTextView else {
                    throw FlightError.message("Missing preview editor")
                }
                editor = field
                let words = "Put Tuesday at noon in my reply"
                selection.editDraft(words)
                _ = selection.offerLocalEdit(for: Command.parse(words))
                try await Task.sleep(for: .milliseconds(150))
                window.contentView?.layoutSubtreeIfNeeded()
                field.setSelectedRange((words as NSString).range(of: "Tuesday at noon"))
            }
            exit(0)
        } catch {
            print(error.localizedDescription)
            exit(1)
        }
    }

    static func write<V: View>(
        _ root: V, width: CGFloat, height: CGFloat, url: URL, dark: Bool = false,
        prepare: ((NSWindow) async throws -> Void)? = nil
    )
        async throws
    {
        let frame = NSRect(x: 0, y: 0, width: width, height: height)
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.isReleasedWhenClosed = false
        let view = NSHostingView(rootView: root.environment(\.colorScheme, dark ? .dark : .light))
        view.sizingOptions = []
        window.contentView = view
        window.setContentSize(frame.size)
        view.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(120))
        if let prepare {
            try await prepare(window)
            try await Task.sleep(for: .milliseconds(120))
        }
        view.layoutSubtreeIfNeeded()
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
            throw FlightError.message("Unable to render \(url.lastPathComponent).")
        }
        view.cacheDisplay(in: view.bounds, to: rep)
        try rep.representation(using: .png, properties: [:])?.write(to: url)
        print("\(url.lastPathComponent) \(rep.pixelsWide) × \(rep.pixelsHigh)")
        window.close()
    }
}

extension Host {
    // Deliver events only inside the app. Test hit testing, movement and release
    // without posting system events or moving the physical pointer.
    private func dragBar(to x: CGFloat) {
        let grip = NSPoint(x: 30, y: panel.frame.height - 28)
        let origin = panel.frame.minX
        let path: [(NSEvent.EventType, CGFloat)] = [
            (.leftMouseDown, origin), (.leftMouseDragged, (origin + x) / 2),
            (.leftMouseDragged, x), (.leftMouseUp, x),
        ]
        for (type, destination) in path {
            let at = NSPoint(x: grip.x + destination - panel.frame.minX, y: grip.y)
            guard
                let event = NSEvent.mouseEvent(
                    with: type, location: at, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: panel.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)
            else { return }
            panel.sendEvent(event)
        }
    }

    func smokeTest() {
        Task {
            func check(_ condition: Bool, _ name: String) {
                print("\(condition ? "PASS" : "FAIL") \(name)")
                if !condition { exit(1) }
            }
            check(state.hotkeyIssue.isEmpty, "global shortcut registration")
            showPanel()
            try? await Task.sleep(for: .milliseconds(300))
            check(panel.isVisible && panel.frame.height > 60, "bar layout")
            check(panel.isKeyWindow, "nonactivating key focus")
            if let frame = panel.screen?.visibleFrame, frame.width > panel.frame.width + 32 {
                let left = frame.minX + 16
                let center = (frame.midX - panel.frame.width / 2).rounded()
                let right = frame.maxX - panel.frame.width - 16
                for (target, x) in [(DockPoint.right, right), (.left, left), (.center, center)] {
                    dragBar(to: x)
                    check(
                        state.preferences.dock == target && abs(panel.frame.minX - x) < 1, "snap to \(target)")
                }
            }
            releaseFocus()
            try? await Task.sleep(for: .milliseconds(80))
            check(!panel.isKeyWindow, "released keyboard focus")
            focus()
            state.liveInstalled = true
            state.preferences.liveEngine = .local
            // Simulate the physical D key on a Cyrillic layout inside this app only.
            guard
                let liveKey = NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [.command, .shift],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                    context: nil, characters: "В", charactersIgnoringModifiers: "В", isARepeat: false,
                    keyCode: 2)
            else { exit(1) }
            NSApp.sendEvent(liveKey)
            try? await Task.sleep(for: .milliseconds(140))
            check(
                state.confirmingLive && state.live == nil && panel.frame.height > 150,
                "Live consent before capture")
            state.escape()
            state.escape()
            check(!state.confirmingLive && state.live == nil, "cancel Live without capture")
            state.live = LiveSession.sample()
            try? await Task.sleep(for: .milliseconds(120))
            check(panel.frame.height > 125, "Live transcript layout")
            state.live?.end()
            state.live = nil
            state.submit("Note Hello from Bellyflop")
            try? await Task.sleep(for: .milliseconds(300))
            check(state.phase == .done("Note at 500, 300 Hello from Bellyflop"), "native note")
            for (goal, reply) in [
                ("Make the background red", "Updated the last drawing."),
                ("Make the text larger", "Enlarged the drawing."),
                ("Remove last drawing", "Removed the last drawing."),
            ] {
                state.submit(goal)
                try? await Task.sleep(for: .milliseconds(120))
                check(state.phase == .done(reply), goal)
            }
            state.submit("Note Clear me")
            try? await Task.sleep(for: .milliseconds(150))
            state.submit("Clear drawings")
            try? await Task.sleep(for: .milliseconds(150))
            check(state.phase == .done("Clear drawings"), "clear marks")
            state.submit("Help")
            try? await Task.sleep(for: .milliseconds(200))
            check(state.phase == .done(Command.help) && panel.frame.height > 135, "help and expansion")
            state.escape()
            state.escape()
            check(state.phase == .idle, "emergency stop")
            toggle()
            check(!panel.isVisible, "dismiss")
            NSApp.terminate(nil)
        }
    }
}

extension Diagnostics {
    static func simulate(_ model: Inference, vision: Bool) async throws {
        let practice = Practice()
        defer { practice.reset() }
        var config = Preferences()
        config.useClassifier = true
        let clock = ContinuousClock.now
        practice.begin(model: model, config: config, vision: vision)
        while practice.phase.active, ContinuousClock.now - clock < .seconds(90) {
            if case .approval(let check) = practice.phase {
                print("Simulated window · \(check.detail)")
                practice.accept(check)
            }
            try await Task.sleep(for: .milliseconds(35))
        }
        print(
            "\(vision ? "Image + text" : "Text") · \(practice.status) · \(practice.count) calls · \(ContinuousClock.now - clock)"
        )
        guard case .done = practice.phase, practice.applied?.name == "Coral" else {
            throw FlightError.message("Practice failed.")
        }
    }
}
