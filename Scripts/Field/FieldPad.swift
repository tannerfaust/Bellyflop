import AppKit

/// Launched only by FieldRoutine. Receipts are fixed names, never input,
/// screen content, window titles, or other information about the desktop.
@main
@MainActor
private enum FieldPad {
    static func main() throws {
        let env = ProcessInfo.processInfo.environment
        guard env["BELLYFLOP_FIELD"] == "1", let path = env["BELLYFLOP_FIELD_SIGNALS"],
            let pid = env["BELLYFLOP_FIELD_PARENT"].flatMap(Int32.init), pid > 1,
            let id = env["BELLYFLOP_FIELD_DISPLAY"].flatMap(UInt32.init)
        else { throw FieldError("Start the field pad through the test runner.") }
        let directory = URL(fileURLWithPath: path, isDirectory: true)
        guard directory.lastPathComponent.hasPrefix("FieldPad-"),
            directory.deletingLastPathComponent().resolvingSymlinksInPath().path
                == FileManager.default.temporaryDirectory.resolvingSymlinksInPath().path
        else { throw FieldError("Invalid receipt directory.") }
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        guard let screen = Field.screen(id) else { throw FieldError("Display unavailable.") }
        let window = PadWindow(
            contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        window.title = "Bellyflop control test"
        window.hasShadow = false
        window.isOpaque = true
        window.animationBehavior = .none
        window.isRestorable = false
        window.isMovable = false
        window.setFrame(screen.frame, display: false)
        let pad = Pad(frame: CGRect(origin: .zero, size: screen.frame.size))
        pad.wantsLayer = true
        pad.addInput()
        window.contentView = pad
        window.initialFirstResponder = pad
        window.makeKeyAndOrderFront(nil)
        app.activate()
        let deadline = ContinuousClock.now + .seconds(env["BELLYFLOP_FIELD_LIVE"] == "1" ? 225 : 40)
        let timer = Timer.scheduledTimer(withTimeInterval: 0.04, repeats: true) { _ in
            MainActor.assumeIsolated {
                guard ContinuousClock.now < deadline, kill(pid, 0) == 0,
                    Field.screen(id)?.frame == window.frame,
                    !Field.exists("stop", directory), FileManager.default.fileExists(atPath: directory.path),
                    !pad.ready || (window.isKeyWindow && app.isActive)
                else {
                    app.terminate(nil)
                    return
                }
                if window.isKeyWindow, window.isVisible, app.isActive {
                    pad.tick(directory)
                }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        app.run()
    }
}

private final class PadWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, event.keyCode == 53 {
            NSApp.terminate(nil)
            return
        }
        super.sendEvent(event)
    }
}

private final class Pad: NSView {
    private let input = NSTextField()
    private let city = NSTextField()
    private let form = ProcessInfo.processInfo.environment["BELLYFLOP_FIELD_FORM"] == "1"
    private var card = FieldCard.controls
    private var drawState: (card: FieldCard, stage: Int)?
    private var cardIndex = 0
    private var stage = 0
    private var reported = 0
    private var grabbed = false
    private var dragged = false
    private var pressed = false
    var ready: Bool { stage > 0 }
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    func addInput() {
        input.frame = box(Field.entry, width: 500, height: 35)
        input.font = .systemFont(ofSize: 17)
        input.alignment = .center
        input.placeholderString = "Unicode typing check"
        input.isEnabled = false
        input.isAutomaticTextCompletionEnabled = false
        addSubview(input)
        if form {
            input.placeholderString = "Name"
            input.setAccessibilityLabel("Name")
            city.frame = box(Field.city, width: 500, height: 35)
            city.placeholderString = "City"
            city.setAccessibilityLabel("City")
            city.isAutomaticTextCompletionEnabled = false
            addSubview(city)
            input.nextKeyView = city
        }
    }

    func tick(_ directory: URL) {
        if stage == 0 { stage = 1 }
        if stage == 1 {
            if let requested = FieldCard.allCases.first(where: {
                Field.exists("show-\(cardIndex)-\($0.rawValue)", directory)
            }) {
                if requested != card {
                    card = requested
                    input.isHidden = card != .controls
                    needsDisplay = true
                    return
                }
                guard drawState?.card == card else { return }
                do {
                    try Field.signal("drawn-\(cardIndex)-\(card.rawValue)", directory)
                    cardIndex += 1
                } catch { NSApp.terminate(nil) }
            }
            guard card == .controls else { return }
        }
        if stage == 1, Field.exists("change", directory) { stage = 2 }
        if stage == 2, Field.exists("focus", directory) {
            input.isEnabled = true
            window?.makeFirstResponder(input)
            if let editor = input.currentEditor() as? NSTextView {
                editor.isAutomaticTextReplacementEnabled = false
                editor.isAutomaticSpellingCorrectionEnabled = false
                editor.isContinuousSpellCheckingEnabled = false
                stage = 3
            }
        }
        let expected =
            ProcessInfo.processInfo.environment["BELLYFLOP_FIELD_VOICE"] == "1" ? "hello" : Field.sample
        if form, stage == 3, Field.exists("verify-form", directory), input.stringValue == "Jordan",
            city.currentEditor()?.string == "London"
        {
            stage = 5
            window?.makeFirstResponder(self)
            input.isEnabled = false
            city.isEnabled = false
        }
        if !form, let editor = input.currentEditor(), editor.string == expected {
            if stage == 3, editor.selectedRange.location == expected.utf16.count { stage = 4 }
            if stage == 4, editor.selectedRange == NSRange(location: Field.sample.utf16.count - 1, length: 0) {
                stage = 5
                window?.makeFirstResponder(self)
                input.isEnabled = false
            }
        }
        guard stage > reported else { return }
        // Let AppKit present through a normal display pass. Drawing synchronously
        // from this timer can leave the previous surface in the compositor.
        guard drawState?.stage == stage && drawState?.card == card else {
            needsDisplay = true
            return
        }
        let receipts = ["ready", "changed", "focused", "unicode", "key", "scroll", "drag", "click"]
        do {
            try Field.signal(form && stage == 5 ? "form" : receipts[stage - 1], directory)
            reported = stage
        } catch { NSApp.terminate(nil) }
    }

    private func box(_ point: CGPoint, width: CGFloat = 160, height: CGFloat = 64) -> NSRect {
        let w = min(bounds.width * (width > 160 ? 0.8 : 0.19), width)
        return NSRect(
            x: bounds.width * point.x / 1000 - w / 2,
            y: bounds.height * point.y / 1000 - height / 2, width: w, height: height)
    }

    override func draw(_ dirtyRect: NSRect) {
        defer { drawState = (card, stage) }
        if card != .controls {
            NSColor.white.setFill()
            bounds.fill()
            let height = min(bounds.height * 0.52, bounds.width * 0.44)
            let rect = NSRect(
                x: bounds.midX - height * 0.78, y: bounds.midY - height / 2,
                width: height * 1.56, height: height)
            let blue = NSColor(srgbRed: 0.06, green: 0.24, blue: 0.81, alpha: 1)
            let red = NSColor(srgbRed: 0.82, green: 0.07, blue: 0.12, alpha: 1)
            switch card {
            case .initial: blue.setFill()
            case .spoken: red.setFill()
            case .typed: NSColor(srgbRed: 0.02, green: 0.47, blue: 0.25, alpha: 1).setFill()
            case .controls: return
            }
            NSBezierPath(roundedRect: rect, xRadius: height * 0.1, yRadius: height * 0.1).fill()
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedDigitSystemFont(ofSize: height * 0.76, weight: .bold),
                .foregroundColor: NSColor.white,
            ]
            let size = card.rawValue.size(withAttributes: attrs)
            card.rawValue.draw(
                at: NSPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2),
                withAttributes: attrs)
            return
        }
        NSColor(srgbRed: 0.06, green: 0.09, blue: 0.17, alpha: 1).setFill()
        bounds.fill()
        func tile(_ at: CGPoint, _ color: NSColor, _ label: String) {
            let rect = box(at)
            color.setFill()
            NSBezierPath(roundedRect: rect, xRadius: 14, yRadius: 14).fill()
            title(label, at, size: 16)
        }
        func title(_ label: String, _ point: CGPoint, size: CGFloat) {
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: size, weight: .semibold), .foregroundColor: NSColor.white,
            ]
            let size = label.size(withAttributes: attrs)
            label.draw(
                at: NSPoint(x: box(point).midX - size.width / 2, y: box(point).midY - size.height / 2),
                withAttributes: attrs)
        }
        let blue = NSColor(srgbRed: 0.13, green: 0.33, blue: 0.82, alpha: 1)
        let green = NSColor(srgbRed: 0.02, green: 0.57, blue: 0.28, alpha: 1)
        title("Bellyflop control test", CGPoint(x: 500, y: 85), size: 23)
        tile(Field.patch, stage < 2 ? .systemRed : green, "")
        tile(Field.wheel, stage >= 6 ? green : blue, "Scroll down")
        tile(Field.source, stage >= 7 ? green : blue, "Drag")
        tile(Field.destination, stage >= 7 ? green : blue, "Drop")
        tile(Field.button, stage >= 8 ? green : blue, "Click")
        title("Move the pointer or press Esc to stop", CGPoint(x: 500, y: 940), size: 15)
    }

    private func hits(_ event: NSEvent, _ p: CGPoint) -> Bool {
        box(p).contains(convert(event.locationInWindow, from: nil))
    }
    override func scrollWheel(with event: NSEvent) {
        if stage == 5, hits(event, Field.wheel), event.scrollingDeltaY < 0 { stage = 6 }
    }
    override func mouseDown(with event: NSEvent) {
        grabbed = stage == 6 && hits(event, Field.source)
        pressed = stage == 7 && hits(event, Field.button)
        dragged = false
    }
    override func mouseDragged(with event: NSEvent) {
        if grabbed, !hits(event, Field.source) { dragged = true }
    }
    override func mouseUp(with event: NSEvent) {
        if grabbed, dragged, hits(event, Field.destination) { stage = 7 }
        if pressed, hits(event, Field.button) { stage = 8 }
        grabbed = false
        pressed = false
    }
}
