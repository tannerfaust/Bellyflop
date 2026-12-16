import AppKit
import Desktop
import Flight
import SwiftUI
import WebKit

@testable import Bellyflop

/// A local-only test app and a second copy hosting an isolated HTML document.
/// The pad, not the controller, checks the resulting field values.
@main @MainActor final class WebCheck: NSObject, WKScriptMessageHandler {
    let env = ProcessInfo.processInfo.environment
    var window: NSWindow?
    var folder: URL!
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let check = WebCheck()
        Task { @MainActor in
            do {
                guard check.env["BELLYFLOP_WEB_TEST"] == "1", CommandLine.arguments.contains("--smoke-test")
                else { throw FlightError.message("Use Scripts/Web/run.sh") }
                if let path = check.env["BELLYFLOP_WEB_PAD"] {
                    check.folder = URL(fileURLWithPath: path)
                    try check.pad()
                } else {
                    try await check.run()
                    exit(0)
                }
            } catch {
                print("FAIL", error.localizedDescription)
                exit(1)
            }
        }
        withExtendedLifetime(check) { app.run() }
    }
    func signal(_ name: String) { try? Data().write(to: folder.appendingPathComponent(name)) }
    func userContentController(
        _ userContentController: WKUserContentController, didReceive message: WKScriptMessage
    ) {
        if let marker = message.body as? String,
            ["ready", "typed", "filled", "done", "edit", "wrong", "changed"].contains(marker)
        {
            signal(marker)
        }
    }
    func pad() throws {
        guard folder.lastPathComponent.hasPrefix("BellyflopWeb-"),
            folder.deletingLastPathComponent().resolvingSymlinksInPath().path
                == FileManager.default.temporaryDirectory.resolvingSymlinksInPath().path
        else { exit(1) }
        let scenario = env["WEB_CASE"] ?? "focus"
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 720, height: 540), styleMask: [.titled, .closable],
            backing: .buffered, defer: false)
        window = win
        win.title = "Bellyflop · Offline WebKit test"
        win.center()
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.userContentController.add(self, name: "receipt")
        let view = WKWebView(frame: win.contentView!.bounds, configuration: config)
        win.contentView = view
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        win.makeFirstResponder(view)
        let draft = """
            <!doctype html><meta charset=utf-8><meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; form-action 'none'">
            <style>body{font:18px system-ui;margin:26px}input,textarea,button{font:inherit;margin:12px}</style>
            <h2>Draft editor</h2>
            <input placeholder="Owner" id="owner" autofocus><br>
            <input aria-label="Project" id="project"><br>
            <section hidden id="more">
              <span id="title">Notes</span><textarea aria-labelledby="title" id="notes"></textarea><br>
              <input type="checkbox" checked id="alerts"><label for="alerts">Reminders</label>
              <button id="show">Show draft</button>
            </section>
            <script>
            const say=x=>webkit.messageHandlers.receipt.postMessage(x)
            onload=()=>setTimeout(()=>say('ready'),250)
            owner.oninput=()=>say('wrong')
            project.oninput=()=>{more.hidden=project.value.length===0}
            show.onclick=()=>{
                if(!owner.value && project.value==='Orchard' && notes.value==='Ready for review' && !alerts.checked)say('done')
                else say('wrong')
            }
            </script>
            """
        view.loadHTMLString(
            scenario == "dynamic"
                ? draft
                : """
                <!doctype html><meta charset=utf-8><meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; form-action 'none'">
                <style>body{font:20px system-ui;margin:32px}input,button{display:block;margin:10px 0 20px;font:inherit}</style>
                <h2>Offline form</h2>
                <label for="who">Full name</label><input id="who" autofocus>
                <input placeholder="Optional reference" id="skip">
                <label>City <input id="town"></label>
                <label><input id="newsletter" type="checkbox" style="display:inline">Newsletter</label>
                <button id="preview">Preview details</button><output></output>
                <script>
                const say=x=>webkit.messageHandlers.receipt.postMessage(x)
                window.onload=()=>{
                    if ('\(scenario)'==='duplicate') skip.setAttribute('aria-label','Full name')
                    if ('\(scenario)'==='occupied') who.value='Existing'
                    who.focus();setTimeout(()=>say('ready'),250)
                }
                function correct(){return who.value==='Jordan Lee' && town.value==='New York' && skip.value==='' && newsletter.checked}
                document.oninput=e=>{say('edit');if(e.target===skip)say('wrong');if(who.value==='Jordan')say('typed');if(correct())say('filled')}
                preview.onclick=()=>{if(correct()){document.querySelector('output').textContent='Details ready';say('done')}}
                </script>
                """, baseURL: nil)
        Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { _ in
            MainActor.assumeIsolated {
                if !FileManager.default.fileExists(atPath: self.folder.path) || !win.isVisible { exit(0) }
                if scenario == "changed",
                    FileManager.default.fileExists(atPath: self.folder.appendingPathComponent("replace").path)
                {
                    try? FileManager.default.removeItem(at: self.folder.appendingPathComponent("replace"))
                    view.loadHTMLString(
                        "<label>Full name<input autofocus></label><script>onload=()=>webkit.messageHandlers.receipt.postMessage('changed');document.oninput=()=>webkit.messageHandlers.receipt.postMessage('edit')</script>",
                        baseURL: nil)
                }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 35) { exit(1) }
    }
    func waitFor(_ name: String) async throws {
        for _ in 0..<80 {
            if FileManager.default.fileExists(atPath: folder.appendingPathComponent(name).path) { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        throw FlightError.message("Missing pad receipt for \(name)")
    }
    func run() async throws {
        guard AXIsProcessTrusted(), CGPreflightPostEventAccess() else {
            throw FlightError.message("Existing control permissions required")
        }
        let before = NSWorkspace.shared.frontmostApplication
        try await Task.sleep(for: .milliseconds(250))
        let host = Bellyflop.Host()
        guard host.state.previewing else { exit(1) }
        let app = host.state
        app.preferences.mode = .fullAccess
        app.preferences.sight = .off
        let scenario = env["WEB_CASE"] ?? "focus"
        guard
            [
                "focus", "ordinary", "workflow", "duplicate", "occupied", "voice", "review", "changed",
                "immediate", "dynamic",
            ].contains(
                scenario)
        else { exit(1) }
        app.preferences.useClassifier = env["WEB_CLASSIFIER"] == "1"
        let reviewing = ["review", "changed", "immediate"].contains(scenario)
        if reviewing { app.preferences.mode = .review }
        defer { app.inference.runtime.stop() }
        host.panel.contentView = NSHostingView(rootView: PanelView(app: app))
        app.runner.yieldFocus = { [weak host] in
            host?.releaseFocus()
        }
        let fm = FileManager.default
        folder = fm.temporaryDirectory.appendingPathComponent(
            "BellyflopWeb-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(
            at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: folder) }
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        config.arguments = ["--smoke-test"]
        config.environment = [
            "BELLYFLOP_WEB_TEST": "1", "BELLYFLOP_WEB_PAD": folder.path, "WEB_CASE": scenario,
        ]
        let padURL = Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("WebPad.app")
        let pad = try await NSWorkspace.shared.openApplication(at: padURL, configuration: config)
        guard pad.processIdentifier != getpid(), pad.bundleIdentifier == "org.bellyflop.WebPad",
            pad.bundleURL?.path == padURL.path
        else { exit(1) }
        defer {
            app.stop()
            host.panel.orderOut(nil)
            if pad.isActive || NSApp.isActive { before?.activate() }
            pad.terminate()
        }
        try await waitFor("ready")
        NSApp.delegate = host
        guard let target = MacDesktop.voiceTarget(), target.pid == pad.processIdentifier else {
            throw FlightError.message("Test page not active")
        }
        app.currentTarget = { MacDesktop.voiceTarget() == target ? target : nil }
        try await Task.sleep(for: .milliseconds(400))
        host.showPanel()
        try await Task.sleep(for: .milliseconds(240))
        if scenario == "focus" { NSApp.activate(ignoringOtherApps: true) }
        try await Task.sleep(for: .milliseconds(350))
        guard MacDesktop.voiceTarget() == target else {
            throw FlightError.message("Command bar failed to return focus to the test page")
        }
        let multi = !["ordinary", "focus"].contains(scenario)
        let request =
            scenario == "dynamic"
            ? "Could you set Project to Orchard, fill in the Notes with Ready for review, uncheck Reminders and press Show draft?"
            : multi
                ? "Put Jordan Lee in Full name and New York in City, check the Newsletter box, then click Preview details"
                : "Type Jordan"
        guard Command.parse(request) != .model else {
            throw FlightError.message("Request fell back to planner")
        }
        if scenario == "voice" {
            app.onVoice(.speechBegan)
            let transcript = env["WEB_TRANSCRIPT"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? request
            guard
                transcript.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
                    == request.lowercased()
            else { throw FlightError.message("Unexpected speech transcript") }
            app.onVoice(.final(transcript))
        } else {
            app.draft = request
            if scenario == "immediate" {
                // Force the race with Send before a workspace observer can run.
                NSWorkspace.shared.notificationCenter.removeObserver(
                    host, name: NSWorkspace.didActivateApplicationNotification, object: nil)
                NSApp.activate(ignoringOtherApps: true)
                try await Task.sleep(for: .milliseconds(100))
                guard MacDesktop.voiceTarget()?.pid == getpid() else { throw CancellationError() }
                app.currentTarget = { [weak app] in
                    app?.desktop.commandTarget() == target ? target : nil
                }
            }
            app.submitDraft()
        }
        var approvals = 0
        for _ in 0..<700 where app.phase.active {
            try await Task.sleep(for: .milliseconds(40))
            if scenario == "immediate", MacDesktop.voiceTarget()?.pid == getpid() { continue }
            guard MacDesktop.voiceTarget() == target else { throw CancellationError() }
            if case .approval(let card) = app.phase {
                guard reviewing, card.kind == .action else {
                    throw FlightError.message("Unexpected approval")
                }
                if scenario == "changed" {
                    signal("replace")
                    try await waitFor("changed")
                    try await Task.sleep(for: .milliseconds(200))
                }
                approvals += 1
                if scenario == "immediate" {
                    NSApp.activate(ignoringOtherApps: true)
                    try await Task.sleep(for: .milliseconds(100))
                }
                app.runner.approve(card)
            }
        }
        let signals = try fm.contentsOfDirectory(atPath: folder.path)
        if scenario == "changed" {
            guard case .failed = app.phase, approvals == 1, !signals.contains("edit") else {
                throw FlightError.message("Page change did not cancel an edit")
            }
        } else if scenario == "duplicate" || scenario == "occupied" {
            guard case .failed(let message) = app.phase,
                message.contains(scenario == "duplicate" ? "More than one" : "empty"),
                !signals.contains("edit"), !signals.contains("done")
            else { throw FlightError.message("Expected refusal, got \(app.phase)") }
        } else {
            guard case .done = app.phase else { throw FlightError.message("Bar result \(app.phase)") }
            try await waitFor(multi ? "done" : "typed")
            guard !signals.contains("wrong"), approvals == (reviewing ? 4 : 0) else {
                throw FlightError.message("Wrong field or review count")
            }
        }
        print("PASS", scenario, "reviews", approvals, "model calls", app.runner.calls)
    }
}
