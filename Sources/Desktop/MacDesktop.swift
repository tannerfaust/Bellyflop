import AppKit
import Flight

/// One desktop per runner. The shell owns task lifetime and local key handling.
/// Nothing is captured or monitored until a task starts.
@MainActor
public final class MacDesktop: Computer {
    public var onTakeover: (() -> Void)?
    public var onEscape: (() -> Void)?
    public var panelOrigin: () -> NSRunningApplication? = { nil }

    // An Accessibility press can activate our process immediately before
    // Send, even before Workspace delivers its activation notification.
    private var commandApplication: NSRunningApplication? {
        let front = NSWorkspace.shared.frontmostApplication
        if front?.processIdentifier == getpid() { return panelOrigin() }
        return front
    }

    public func commandTarget() -> VoiceTarget? {
        guard let app = commandApplication, let display = try? DisplaySpace.underPointer() else { return nil }
        return VoiceTarget(pid: app.processIdentifier, displayID: display.id)
    }

    private func returnFromPanel(to app: NSRunningApplication, token: Int) async throws {
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == getpid() else { return }
        guard panelOrigin() == app || requestedBrowser == app,
            !app.isTerminated, app.processIdentifier != getpid()
        else {
            throw DesktopError.stale
        }
        NSApp.yieldActivation(to: app)
        app.activate()
        let deadline = ContinuousClock.now + .milliseconds(350)
        while NSWorkspace.shared.frontmostApplication?.processIdentifier == getpid() {
            guard .now < deadline else { throw DesktopError.stale }
            try await Task.sleep(for: .milliseconds(12))
            guard active, generation == token else { throw CancellationError() }
        }
        guard NSWorkspace.shared.frontmostApplication == app else { throw DesktopError.stale }
    }

    private let feed = ScreenFeed()
    private let overlay = Overlay()
    private var eventMonitor: Any?
    private var observed:
        (screen: DisplaySpace, focus: Focus, pointer: CGPoint, source: MarkSource, frame: Frame)?
    private var submittedFocus: Focus?
    private var requestedBrowser: NSRunningApplication?
    // A planner may wait or ask for review after opening Find. Keep the
    // confirmed field pinned across those observations until text is sent.
    private var findFocus: Focus?
    private var formFocus: (label: String, focus: Focus)?
    private var named: NamedControl?
    private var active = false
    private var generation = 0

    public init() {}

    public static func voiceTarget() -> VoiceTarget? {
        guard let app = NSWorkspace.shared.frontmostApplication,
            let screen = try? DisplaySpace.underPointer()
        else { return nil }
        return VoiceTarget(pid: app.processIdentifier, displayID: screen.id)
    }

    /// Invalidate the previous command's pixels and target even if voice or
    /// takeover monitoring remains active across consecutive commands.
    public func endObservation() {
        generation &+= 1
        observed = nil
        submittedFocus = nil
        requestedBrowser = nil
        findFocus = nil
        formFocus = nil
        named = nil
        feed.stop()
        overlay.hideCursor()
    }

    public func monitor(_ enabled: Bool) {
        if !enabled {
            active = false
            endObservation()
            if let eventMonitor { NSEvent.removeMonitor(eventMonitor) }
            eventMonitor = nil
            return
        }
        guard !active else { return }
        active = true
        let mask: NSEvent.EventTypeMask = [
            .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged,
            .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel, .keyDown,
        ]
        eventMonitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] event in
            guard let self, self.active, !Input.isOurs(event.cgEvent) else { return }
            if event.type == .keyDown && event.keyCode == 53 {
                if !event.isARepeat { self.onEscape?() }
            } else {
                self.onTakeover?()
            }
        }
    }

    /// The review cursor is visual only. Moving the real pointer requires perform().
    public func preview(_ point: Point?, displayID: UInt32) {
        guard let point, let display = try? DisplaySpace.resolve(displayID),
            let p = try? display.position(point)
        else {
            overlay.hideCursor()
            return
        }
        overlay.showCursor(at: p, on: display, preview: true)
    }

    public func clear() { overlay.clear() }

    public func restyleLastMark(color: String?, background: String?) throws {
        try overlay.restyleLast(color: color, background: background)
    }

    public func removeLastMark() throws { try overlay.removeLast() }

    public func resizeLastMark(larger: Bool) throws { try overlay.resizeLast(larger: larger) }

    /// Compare the provider's last Live image with a new task observation.
    /// This cannot authorize input. The runner checks session identity and
    /// freshness, and perform() separately rechecks focus and raw pixels.
    public func validateLive(_ action: Action, against jpeg: Data, on observation: Observation) throws {
        try Task.checkCancellation()
        try action.validate()
        let targets: [Point]
        switch action {
        case .click(let point, _, _), .move(let point), .scroll(_, .some(let point)):
            targets = [point]
        case .drag(let from, let to):
            targets = [from, to]
        case .mark(let mark):
            targets = Self.markTargets(mark)
        case .sketch(let marks, _):
            targets = marks.flatMap { Self.markTargets($0) }
        case .scroll(_, nil):
            guard let observed else { throw DesktopError.changed }
            let rect = observed.screen.quartz
            let point = observed.pointer
            guard rect.contains(point) else { throw DesktopError.display }
            targets = [
                Point(
                    Int(((point.x - rect.minX) * 1000 / rect.width).rounded()),
                    Int(((point.y - rect.minY) * 1000 / rect.height).rounded()))
            ]
        default:
            return
        }
        guard !observation.secure else { throw DesktopError.secure }
        if let observed {
            guard observed.source.screenBacked, observed.focus.app.processIdentifier == observation.pid,
                observed.screen.id == observation.displayID
            else { throw DesktopError.stale }
        }
        guard let current = observation.jpeg else { throw DesktopError.changed }
        if action.controlsMac {
            try TargetCheck.verifyLive(targets, live: jpeg, current: current)
        } else {
            try TargetCheck.verifyLiveDrawing(targets, live: jpeg, current: current)
        }
    }

    /// A box can surround a changed label even if both corners stayed blank.
    private static func markTargets(_ mark: Mark) -> [Point] {
        let start = mark.start
        guard let end = mark.end else { return [start] }
        let center = Point((start.x + end.x) / 2, (start.y + end.y) / 2)
        return [start, center, end]
    }

    public func pinBrowserTarget(_ browser: BrowserVisit.Browser) throws -> VoiceTarget {
        let url = try AppTarget.browser(browser)
        guard let id = Bundle(url: url)?.bundleIdentifier else { throw DesktopError.unknownApp }
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: id)
        guard apps.count == 1, let app = apps.first, !app.isHidden, !app.isTerminated,
            let front = NSWorkspace.shared.frontmostApplication,
            front == app || front.processIdentifier == getpid()
        else { throw FlightError.message("Bring the page in \(browser.rawValue) to the front and try again.") }
        let display = try DisplaySpace.underPointer()
        let focus = try Focus(application: app)
        guard !focus.secure else { throw DesktopError.secure }
        guard focus.window != nil else {
            throw FlightError.message("Select the tab in \(browser.rawValue) first.")
        }
        requestedBrowser = app
        submittedFocus = focus
        return VoiceTarget(pid: app.processIdentifier, displayID: display.id)
    }

    public func pinKeyboardTarget() throws -> VoiceTarget? {
        let display = try DisplaySpace.underPointer()
        guard let app = commandApplication else { throw DesktopError.noEditor }
        let focus = try Focus(application: app)
        guard !focus.secure else { throw DesktopError.secure }
        guard focus.app.processIdentifier != getpid() else { throw DesktopError.noEditor }
        submittedFocus = focus
        return VoiceTarget(pid: focus.app.processIdentifier, displayID: display.id)
    }

    private func verifyFindFocus(_ focus: Focus) throws {
        guard let findFocus else { return }
        guard focus.app.processIdentifier == findFocus.app.processIdentifier,
            focus.window == findFocus.window, focus.element == findFocus.element, !focus.secure
        else { throw DesktopError.stale }
    }

    public func observe(image: Bool, ocr: Bool) async throws -> Observation {
        try Task.checkCancellation()
        guard active else { throw DesktopError.inactive }
        let token = generation
        let display = try DisplaySpace.underPointer()
        if let pinned = submittedFocus {
            try await returnFromPanel(to: pinned.app, token: token)
        }
        var focus = try Focus()
        let pid = focus.app.processIdentifier
        try verifyFindFocus(focus)
        if let pinned = submittedFocus {
            submittedFocus = nil
            guard pinned.app.processIdentifier == pid, pinned.window == focus.window else {
                throw DesktopError.stale
            }
            if pinned.element == nil, pinned.window != nil, !focus.secure {
                // WebKit can publish the focused element after its window.
                // Require two consistent reads. Never replace a known target.
                let deadline = ContinuousClock.now + .milliseconds(240)
                repeat {
                    try await Task.sleep(for: .milliseconds(30))
                    guard active, generation == token else { throw CancellationError() }
                    let next = try Focus()
                    guard next.app == pinned.app, next.window == pinned.window,
                        try DisplaySpace.underPointer() == display
                    else { throw DesktopError.stale }
                    guard !next.secure else { throw DesktopError.secure }
                    if let element = focus.element {
                        guard element == next.element else { throw DesktopError.stale }
                        break
                    }
                    guard .now < deadline else { throw DesktopError.noEditor }
                    focus = next
                } while true
            } else if pinned.element != focus.element {
                throw DesktopError.stale
            }
        }
        let name = focus.app.localizedName ?? "Unknown app"
        var pointer = CGEvent(source: nil)?.location ?? .zero
        let windowPoint = display.windowPoint(pointer)
        if !display.quartz.contains(pointer)
            || (NSApp?.windows ?? []).contains(where: {
                $0.isVisible && !$0.ignoresMouseEvents && $0.frame.contains(windowPoint)
            })
        {
            pointer = CGPoint(x: display.quartz.midX, y: display.quartz.midY)
        }
        observed = nil
        var frame = Frame()
        if image || ocr {
            guard pid != getpid(), !AppTarget.protected(name: name, bundleID: focus.app.bundleIdentifier) else {
                feed.stop()
                throw DesktopError.protectedApp
            }
            guard !focus.secure else {
                feed.stop()
                return Observation(app: name, pid: pid, displayID: display.id, secure: true)
            }
            frame = try await feed.read(display, jpeg: image, ocr: ocr)
            try Task.checkCancellation()
            guard token == generation else { throw CancellationError() }
            let current = try Focus()
            try verifyFindFocus(current)
            guard current.app.processIdentifier == pid else {
                feed.stop()
                throw DesktopError.stale
            }
            if current.secure {
                feed.stop()
                return Observation(app: name, pid: pid, displayID: display.id, secure: true)
            }
        } else {
            feed.stop()
        }
        let scene = Observation(
            app: name, pid: pid, displayID: display.id, jpeg: frame.jpeg, text: frame.text,
            secure: focus.secure)
        observed = (display, focus, pointer, MarkSource(scene: scene, screenBacked: image || ocr), frame)
        return scene
    }

    public func checkFindOrigin(on scene: Observation, afterWait: Bool) throws {
        try checkKeyboardTarget(on: scene, typing: false, afterWait: afterWait)
    }

    public func checkTypingTarget(on scene: Observation) throws {
        try checkKeyboardTarget(on: scene, typing: true, afterWait: true)
    }

    public func prepareNamedStep(_ step: NamedStep, on scene: Observation) throws {
        guard active, let observed, scene.isSameCapture(as: observed.source.scene) else {
            throw DesktopError.stale
        }
        try checkKeyboardTarget(on: scene, typing: false, afterWait: true)
        let next = try NamedControl.resolve(step, focus: observed.focus, display: observed.screen)
        if let named, named.window != next.window || named.document != next.document {
            throw DesktopError.stale
        }
        named = next
    }

    public func checkFormField(_ label: String, characters: Int, on scene: Observation) throws {
        try checkTypingTarget(on: scene)
        guard let current = observed?.focus, let element = current.element else { throw DesktopError.stale }
        if let last = formFocus {
            guard current.app == last.focus.app, current.window == last.focus.window,
                (last.label == label) == (element == last.focus.element)
            else { throw DesktopError.stale }
        }
        guard current.matchesFormField(label, characters: characters) else {
            throw FlightError.message("Stopped at “\(label)”. Check the field name, contents and Tab order.")
        }
        formFocus = (label, current)
    }

    private func checkKeyboardTarget(on scene: Observation, typing: Bool, afterWait: Bool) throws {
        guard active, let observed, observed.screen.id == scene.displayID,
            observed.focus.app.processIdentifier == scene.pid
        else { throw DesktopError.stale }
        let target = observed.focus
        guard scene.pid != getpid(),
            !AppTarget.protected(name: target.app.localizedName, bundleID: target.app.bundleIdentifier)
        else { throw DesktopError.protectedApp }
        guard AXIsProcessTrusted() else { throw DesktopError.inaccessible }
        guard !scene.secure, !target.secure else { throw DesktopError.secure }
        // The first Find observation already captured focus. Never replace its anchor.
        guard typing || target.window != nil else { throw DesktopError.stale }
        let current = afterWait ? try Focus() : target
        guard !current.secure else { throw DesktopError.secure }
        guard current.app.processIdentifier == scene.pid, current.window == target.window,
            current.element == target.element
        else { throw DesktopError.stale }
        guard !typing || current.acceptsText else { throw DesktopError.noEditor }
        if NSScreen.screens.count > 1 { try current.verifyKeyboardDisplay(observed.screen) }
    }

    public func observeFindField(after scene: Observation) async throws -> Observation {
        guard let original = observed, original.screen.id == scene.displayID,
            original.focus.app.processIdentifier == scene.pid, original.focus.window != nil
        else { throw DesktopError.stale }
        let token = generation
        let deadline = ContinuousClock.now + .milliseconds(1400)
        repeat {
            try await Task.sleep(for: .milliseconds(65))
            guard active, generation == token else { throw CancellationError() }
            let next = try await observe(image: false, ocr: false)
            guard let current = observed, next.pid == scene.pid, current.screen == original.screen,
                current.focus.window == original.focus.window
            else { throw DesktopError.stale }
            guard !next.secure else { throw DesktopError.secure }
            // A pre-existing search box is not evidence that Command-F worked.
            if current.focus.element != original.focus.element && current.focus.isFindField {
                findFocus = current.focus
                return next
            }
        } while .now < deadline
        throw DesktopError.noFindField
    }

    public func perform(_ action: Action, on scene: Observation, pace: Pace) async throws {
        try Task.checkCancellation()
        try action.validate()
        switch action {
        case .clear: clear()
        case .mark(let mark):
            guard active, let observed else { throw DesktopError.inactive }
            let token = generation
            let display = observed.screen
            let focus = observed.focus
            try await observed.source.draw(
                mark, on: scene,
                check: {
                    guard token == generation, active else { throw CancellationError() }
                    let current = try Focus()
                    guard !current.secure else { throw DesktopError.secure }
                    // Guide can run without Accessibility. Compare any identities we did observe.
                    guard current.app == focus.app, current.window == focus.window,
                        current.element == focus.element, NSWorkspace.shared.frontmostApplication == focus.app
                    else { throw DesktopError.stale }
                    guard try DisplaySpace.underPointer() == display else { throw DesktopError.display }
                },
                verify: { try await feed.verify($0, on: display) },
                add: { try overlay.add(mark, on: display) })
        case .wait(let ms): try await Task.sleep(for: .milliseconds(ms))
        case .answer, .ask: return
        case .visit(let visit):
            guard active else { throw DesktopError.inactive }
            let browser = try AppTarget.browser(visit.browser)
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = true
            configuration.createsNewApplicationInstance = false
            try Task.checkCancellation()
            _ = try await NSWorkspace.shared.open(
                [visit.url], withApplicationAt: browser, configuration: configuration)
        case .open(let name):
            guard active else { throw DesktopError.inactive }
            let url = try AppTarget.application(named: name)
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = true
            configuration.createsNewApplicationInstance = false
            try Task.checkCancellation()
            _ = try await NSWorkspace.shared.openApplication(at: url, configuration: configuration)
        default:
            guard action.controlsMac else { throw DesktopError.badEvent }
            try await control(action, scene, pace)
            if case .type = action { findFocus = nil }
        }
    }

    /// Bind the drawing to the observed text and image. A newer observation
    /// in the same app may have replaced the raw reference or turned capture off.
    @MainActor
    struct MarkSource {
        let scene: Observation
        let screenBacked: Bool

        func draw(
            _ mark: Mark, on request: Observation, check: () throws -> Void,
            verify: ([Point]) async throws -> Void, add: () throws -> Void
        ) async throws {
            guard !scene.secure, !request.secure else { throw DesktopError.secure }
            guard request.pid == scene.pid, request.displayID == scene.displayID, request.app == scene.app,
                request.text == scene.text, request.jpeg == scene.jpeg
            else { throw DesktopError.stale }
            try check()
            if screenBacked {
                try await verify(MacDesktop.markTargets(mark))
                try Task.checkCancellation()
                try check()
            }
            try Task.checkCancellation()
            try add()
        }
    }

    private func control(_ action: Action, _ scene: Observation, _ pace: Pace) async throws {
        guard active, eventMonitor != nil, let observed else { throw DesktopError.inactive }
        let token = generation
        let display = observed.screen
        let focus = observed.focus
        guard scene.displayID == display.id else { throw DesktopError.stale }
        let input = try Input()
        let keyboardDisplay: DisplaySpace?
        switch action {
        case .type, .key:
            keyboardDisplay = NSScreen.screens.count > 1 ? display : nil
        default: keyboardDisplay = nil
        }

        func check() throws {
            try Task.checkCancellation()
            guard generation == token, active else { throw CancellationError() }
            // Recheck the current observation after waits, including the final owner lookup.
            if case .click = action, self.observed?.source.scene.isSameCapture(as: scene) != true {
                throw DesktopError.stale
            }
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == scene.pid,
                NSApp?.keyWindow == nil
            else { throw DesktopError.stale }
        }

        func preflight(at position: CGPoint? = nil, typing: Bool = false, secondClick: Bool = false) throws {
            try check()
            guard try DisplaySpace.resolve(scene.displayID) == display else { throw DesktopError.display }
            try focus.validate(
                scene, typing: typing, selectionMayChange: secondClick, keyboardDisplay: keyboardDisplay)
            if let position {
                let owner = try Focus.validateDestination(position, on: display)
                try Focus.validateOwner(for: action, expected: focus.app, hit: owner)
            }
            try check()
        }

        func move(to point: CGPoint, virtualOnly: Bool = false) async throws {
            let start = CGEvent(source: nil)?.location ?? point
            for next in Input.path(from: start, to: point, pace: pace) {
                try check()
                overlay.showCursor(at: next, on: display)
                if !virtualOnly { try input.mouse(.mouseMoved, at: next).post(tap: .cghidEventTap) }
                try await Task.sleep(for: .milliseconds(14))
            }
        }

        // Only wait for our own panel to yield. Never wait for another app or
        // a different editor to become the original target again.
        try await returnFromPanel(to: focus.app, token: token)
        let deadline = ContinuousClock.now + .milliseconds(240)
        repeat {
            try await Task.sleep(for: .milliseconds(16))
            guard active, generation == token else { throw CancellationError() }
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == scene.pid else {
                throw DesktopError.stale
            }
        } while NSApp?.keyWindow != nil && .now < deadline
        try preflight()
        switch action {
        case .named(let step):
            guard let named, named.step == step else { throw DesktopError.stale }
            let now = try Focus()
            guard now.window == named.window else { throw DesktopError.stale }
            try await named.run(now, check: check) { field, value in
                for units in KeyPress.chunks(value) {
                    try check()
                    try field.validate(scene, typing: true, selectionMayChange: false, keyboardDisplay: display)
                    for event in try input.keys(text: units) { event.post(tap: .cghidEventTap) }
                    try await Task.sleep(for: .milliseconds(24))
                }
            }
        case .move(let p):
            try await move(to: display.position(p))

        case .click(let p, let count, let right):
            let target = try display.position(p)
            // Animate the agent, avoiding hover effects until after comparison.
            try await move(to: target, virtualOnly: true)
            try preflight()
            // A direct label click uses the text-only observation. A planner
            // targeting the same center must pass the additional check too.
            let checkLine = count == 1 && !right && scene.jpeg == nil
            if checkLine {
                guard observed.frame.jpeg == nil, observed.source.scene.text == scene.text else {
                    throw DesktopError.stale
                }
            }
            try await feed.verify([p], on: display, click: checkLine ? observed.frame : nil)
            for index in 1...count {
                if index > 1 { try await Task.sleep(for: .milliseconds(50)) }
                // The first click can legitimately change the selection.
                try preflight(at: target, secondClick: index > 1)
                let down = try input.mouse(
                    right ? .rightMouseDown : .leftMouseDown, at: target,
                    right: right, count: index)
                let up = try input.mouse(
                    right ? .rightMouseUp : .leftMouseUp, at: target,
                    right: right, count: index)
                down.post(tap: .cghidEventTap)
                up.post(tap: .cghidEventTap)
            }

        case .drag(let a, let b):
            let start = try display.position(a)
            let end = try display.position(b)
            try await move(to: start, virtualOnly: true)
            try preflight()
            try await feed.verify([a, b], on: display)
            try preflight(at: start)
            try Focus.validateDestination(end, on: display)
            try check()
            let release = try input.mouse(.leftMouseUp, at: start)
            try input.mouse(.leftMouseDown, at: start).post(tap: .cghidEventTap)
            // Release at the last reached point on cancellation or loss of focus.
            defer { release.post(tap: .cghidEventTap) }
            try await Task.sleep(for: .milliseconds(60))
            for next in Input.path(from: start, to: end, pace: pace) {
                try check()
                overlay.showCursor(at: next, on: display)
                try input.mouse(.leftMouseDragged, at: next).post(tap: .cghidEventTap)
                release.location = next
                try await Task.sleep(for: .milliseconds(16))
            }

        case .scroll(let delta, let p):
            let target = try p.map(display.position) ?? observed.pointer
            try await move(to: target)
            try preflight(at: target)
            try input.scroll(delta, at: target).post(tap: .cghidEventTap)

        case .type(let string):
            let delay: Int =
                switch pace {
                case .deliberate: 75
                case .balanced: 24
                case .fast: 5
                }
            for units in KeyPress.chunks(string) {
                try preflight(typing: true)
                for event in try input.keys(text: units) { event.post(tap: .cghidEventTap) }
                try await Task.sleep(for: .milliseconds(delay))
            }

        case .key(let chord):
            for event in try input.keys(KeyPress(chord)) { event.post(tap: .cghidEventTap) }

        default: throw DesktopError.badEvent
        }
    }
}
