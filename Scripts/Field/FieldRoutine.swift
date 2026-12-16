import AppKit

struct FieldError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

/// Displayed in order. The muted question must require a new observation.
enum FieldCard: String, CaseIterable {
    case controls = "pad"
    case initial = "61"
    case spoken = "83"
    case typed = "27"

    var next: Self? {
        switch self {
        case .initial: .spoken
        case .spoken: .typed
        case .typed, .controls: nil
        }
    }
}

enum Field {
    static let sample = "Bellyflop café 🫧 test"
    static let patch = CGPoint(x: 500, y: 240)
    static let entry = CGPoint(x: 500, y: 415)
    static let city = CGPoint(x: 500, y: 490)
    static let wheel = CGPoint(x: 250, y: 605)
    static let source = CGPoint(x: 500, y: 605)
    static let destination = CGPoint(x: 750, y: 605)
    static let button = CGPoint(x: 500, y: 800)

    @MainActor static func screen(_ id: UInt32) -> NSScreen? {
        NSScreen.screens.first {
            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == id
        }
    }

    static func signal(_ name: String, _ directory: URL) throws {
        try Data().write(to: directory.appendingPathComponent(name), options: .atomic)
    }

    static func exists(_ name: String, _ directory: URL) -> Bool {
        FileManager.default.fileExists(atPath: directory.appendingPathComponent(name).path)
    }
}

#if !FIELD_PAD
    import Desktop
    import Flight
    import ImageIO

    private final class OfflineOnly: Reasoner {
        func predict(_ request: Request) async throws -> Reply { throw FieldError("Unexpected model request.") }
    }

    /// Test-only. Both this file and the pad are deliberately outside the product.
    @MainActor
    public enum FieldRoutine {
        /// The first card is visible when this callback runs. Each advance()
        /// displays the next card. Shut down capture before returning.
        public typealias LiveCheck =
            @MainActor (
                _ target: VoiceTarget, _ advance: @MainActor () async throws -> Void
            ) async throws -> Void

        public typealias VoiceCheck = @MainActor (VoiceTarget) async throws -> Void

        public static func run(
            padURL: URL, controls: Bool = true, voiceCheck: VoiceCheck? = nil, liveCheck: LiveCheck? = nil
        ) async throws {
            guard ProcessInfo.processInfo.environment["BELLYFLOP_FIELD"] == "1"
            else { throw FieldError("Set BELLYFLOP_FIELD=1 explicitly to run real controls.") }
            guard AXIsProcessTrusted(), !controls || CGPreflightPostEventAccess(),
                CGPreflightScreenCaptureAccess()
            else { throw FieldError("Existing Accessibility and Screen Recording permissions required.") }
            if NSApp == nil { NSApplication.shared.setActivationPolicy(.accessory) }
            guard let pad = Bundle(url: padURL), pad.bundleIdentifier == "org.bellyflop.FieldPad",
                pad.executableURL?.lastPathComponent == "FieldPad",
                let id = MacDesktop.voiceTarget()?.displayID, let screen = Field.screen(id),
                screen.frame.width >= 700, screen.frame.height >= 540, NSApp.keyWindow == nil
            else { throw FieldError("Expected the bundled test pad, usable display and inactive host.") }

            let previous = NSWorkspace.shared.frontmostApplication
            let files = FileManager.default
            let directory = files.temporaryDirectory.appendingPathComponent(
                "FieldPad-\(UUID())", isDirectory: true)
            try files.createDirectory(
                at: directory, withIntermediateDirectories: false,
                attributes: [.posixPermissions: 0o700])
            defer { try? files.removeItem(at: directory) }
            // A visible nonactivating host surface lets ScreenCaptureKit resolve
            // the runner for the same mandatory self-exclusion used in production.
            let anchor = NSPanel(
                contentRect: NSRect(x: screen.frame.midX, y: screen.frame.midY, width: 4, height: 4),
                styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
            anchor.ignoresMouseEvents = true
            anchor.hasShadow = false
            anchor.orderFrontRegardless()
            defer { anchor.orderOut(nil) }
            let config = NSWorkspace.OpenConfiguration()
            let form =
                controls && voiceCheck == nil && liveCheck == nil
                && ProcessInfo.processInfo.environment["BELLYFLOP_FIELD_FORM"] == "1"
            config.createsNewApplicationInstance = true
            config.activates = true
            config.environment = [
                "BELLYFLOP_FIELD": "1", "BELLYFLOP_FIELD_SIGNALS": directory.path,
                "BELLYFLOP_FIELD_DISPLAY": String(id), "BELLYFLOP_FIELD_PARENT": String(getpid()),
                "BELLYFLOP_FIELD_LIVE": liveCheck == nil && voiceCheck == nil ? "0" : "1",
                "BELLYFLOP_FIELD_VOICE": voiceCheck == nil ? "0" : "1",
                "BELLYFLOP_FIELD_FORM": form ? "1" : "0",
            ]
            let app = try await NSWorkspace.shared.openApplication(at: padURL, configuration: config)
            let pid = app.processIdentifier
            guard pid > 1, pid != getpid(), app.bundleIdentifier == pad.bundleIdentifier,
                app.executableURL?.resolvingSymlinksInPath() == pad.executableURL?.resolvingSymlinksInPath()
            else { throw FieldError("Refusing an unexpected target process.") }
            defer {
                let foreground = NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
                if !app.isTerminated { app.terminate() }
                if foreground, let previous, !previous.isTerminated { previous.activate() }
            }
            let target = VoiceTarget(pid: pid, displayID: id)
            let bounds = CGDisplayBounds(id)
            let desktop = MacDesktop()
            let live = LiveScreenSource()
            var deadline = ContinuousClock.now + .seconds(liveCheck == nil && voiceCheck == nil ? 30 : 180)

            func validate() throws {
                try Task.checkCancellation()
                guard !app.isTerminated, MacDesktop.voiceTarget() == target, app.isActive,
                    CGDisplayBounds(id) == bounds, NSApp.keyWindow == nil, AXIsProcessTrusted(),
                    !controls || CGPreflightPostEventAccess(), CGPreflightScreenCaptureAccess(),
                    ContinuousClock.now < deadline
                else {
                    throw FieldError("Pad, display, permission or foreground changed, or deadline exceeded.")
                }
            }

            func requirePad(_ targets: [CGPoint], stage: String) throws {
                try validate()
                let root = AXUIElementCreateSystemWide()
                AXUIElementSetMessagingTimeout(root, 0.15)
                for (index, point) in targets.enumerated() {
                    let x = bounds.minX + bounds.width * point.x / 1000
                    let y = bounds.minY + bounds.height * point.y / 1000
                    var hit: AXUIElement?
                    var owner: pid_t = 0
                    let result = AXUIElementCopyElementAtPosition(root, Float(x), Float(y), &hit)
                    let label = "\(stage), point \(index + 1)/\(targets.count), AX hit \(result.rawValue)"
                    guard result == .success, let hit else { throw FieldError("\(label). No hit.") }
                    let lookup = AXUIElementGetPid(hit, &owner)
                    guard lookup == .success else { throw FieldError("\(label), AX owner \(lookup.rawValue).") }
                    guard owner == pid else {
                        // Never expose unrelated bundle identifiers, names, titles or PIDs.
                        let known = [
                            "org.bellyflop.FieldRunner", "io.github.tannerfaust.Bellyflop",
                            "com.apple.systemuiserver", "com.apple.finder", "com.apple.dock",
                            "com.apple.WindowManager",
                        ]
                        let bundle = NSRunningApplication(processIdentifier: owner)?.bundleIdentifier
                        let safe = known.first { $0.lowercased() == bundle?.lowercased() } ?? "other"
                        throw FieldError("\(label), owner \(safe).")
                    }
                }
            }

            func wait(_ name: String, starting: Bool = false) async throws {
                let until = ContinuousClock.now + .seconds(starting ? 6 : 3)
                while !Field.exists(name, directory) {
                    if !starting { try validate() }
                    guard !app.isTerminated, ContinuousClock.now < until else {
                        throw FieldError("Missing pad receipt for \(name).")
                    }
                    try await Task.sleep(for: .milliseconds(35))
                }
                try validate()
            }

            var cardIndex = 0
            func showCard(_ card: FieldCard) async throws {
                let name = card.rawValue
                let center = CGPoint(x: 500, y: 500)
                try requirePad([center], stage: "before card \(name)")
                let request = "\(cardIndex)-\(name)"
                try Field.signal("show-\(request)", directory)
                try await wait("drawn-\(request)")
                cardIndex += 1
                // Allow two 6 fps stream intervals for the compositor to present it.
                try await Task.sleep(for: .milliseconds(350))
                try requirePad([center], stage: "after card \(name)")
            }

            func perform(_ action: Action, receipt: String, at points: [CGPoint], vision: Bool = false)
                async throws
            {
                try requirePad(points, stage: "\(receipt) observation")
                let observation = try await desktop.observe(image: vision, ocr: false)
                guard observation.pid == pid, observation.displayID == id, !observation.secure
                else { throw FieldError("Rejected an unpinned observation.") }
                try requirePad(points, stage: "\(receipt) input")
                try await desktop.perform(action, on: observation, pace: .balanced)
                try await wait(receipt)
                desktop.endObservation()
                print("PASS  \(receipt)")
            }

            func nextFrame(_ expected: String, card: Bool = false) async throws -> Data {
                let until = ContinuousClock.now + .seconds(5)
                var idle = 0
                var colors = [String: Int]()
                var resolution = "none"
                defer {
                    print(
                        "Field expected \(expected), JPEG \(resolution), red \(colors["red", default: 0]), blue \(colors["blue", default: 0]), green \(colors["green", default: 0]), other \(colors["other", default: 0]), no image \(idle)."
                    )
                }
                while ContinuousClock.now < until {
                    try validate()
                    if let data = try await live.latest() {
                        let marker = try marker(in: data, card: card)
                        resolution = marker.resolution
                        colors[marker.color, default: 0] += 1
                        if marker.color == expected { return data }
                    } else {
                        idle += 1
                    }
                    try await Task.sleep(for: .milliseconds(80))
                }
                try requirePad([Field.patch], stage: "\(expected) timeout")
                throw FieldError("No live frame with the expected color.")
            }

            func checkLive() async throws {
                defer { live.stop() }
                try requirePad(
                    [Field.patch, Field.entry, Field.wheel, Field.source, Field.destination, Field.button],
                    stage: "live start")
                try await live.start(on: target)
                let red = try await nextFrame("red")
                var idle = false
                // A change followed by a return to the initial image is fresh.
                // Only two consecutive deliveries can be duplicates.
                var last = red
                for _ in 0..<5 {
                    try await Task.sleep(for: .milliseconds(190))
                    try validate()
                    if let other = try await live.latest() {
                        guard other != last else { throw FieldError("Duplicate live frame emitted.") }
                        last = other
                        print("Field check. Changed JPEG during idle check.")
                    } else {
                        idle = true
                    }
                }
                guard idle else { throw FieldError("Live feed never went idle.") }
                try Field.signal("change", directory)
                try await wait("changed")
                let green = try await nextFrame("green")
                live.stop()
                guard try await live.latest() == nil else { throw FieldError("Frame after stop.") }
                try requirePad([Field.patch], stage: "live validation")
                let snapshot = try await desktop.observe(image: true, ocr: false)
                try validate()
                guard snapshot.pid == pid, snapshot.displayID == id else { throw FieldError("Unpinned frame.") }
                let action = Action.move(normalized(Field.patch))
                try desktop.validateLive(action, against: green, on: snapshot)
                var rejected = false
                do { try desktop.validateLive(action, against: red, on: snapshot) } catch { rejected = true }
                guard rejected else { throw FieldError("Changed visual target accepted.") }
                desktop.endObservation()
                print("PASS  live start, idle, change, stop and validation")
            }

            try await wait("ready", starting: true)
            let run = Task {
                try await Task.sleep(for: .milliseconds(800))
                if liveCheck == nil, voiceCheck == nil,
                    ProcessInfo.processInfo.environment["BELLYFLOP_FIELD_CYCLES"] == "1"
                {
                    try await live.start(on: target)
                    defer { live.stop() }
                    for index in 0..<18 {
                        let blue = index.isMultiple(of: 2)
                        try await showCard(blue ? .initial : .spoken)
                        _ = try await nextFrame(blue ? "blue" : "red", card: true)
                    }
                    print("PASS  18 alternating cards in a continuous screen stream")
                    return
                }
                if let liveCheck {
                    var card = FieldCard.initial
                    try await showCard(card)
                    try await liveCheck(target) {
                        guard let next = card.next else { throw FieldError("No more Live test cards.") }
                        try await showCard(next)
                        card = next
                    }
                    try await showCard(.controls)
                    deadline = ContinuousClock.now + .seconds(30)
                }
                if form {
                    try Field.signal("change", directory)
                    try await wait("changed")
                } else {
                    try await checkLive()
                }
                guard controls else { return }
                try Field.signal("focus", directory)
                try await wait("focused")
                if let voiceCheck {
                    deadline = .now + .seconds(120)
                    try requirePad([Field.entry], stage: "before spoken edit")
                    try await voiceCheck(target)
                    try await wait("unicode")
                    try requirePad([Field.entry], stage: "after spoken edit")
                    print("PASS  speech to real text field")
                    return
                }
                if form {
                    let runner = Runner(computer: desktop, model: OfflineOnly())
                    defer { runner.stop() }
                    var settings = Settings()
                    settings.mode = .fullAccess
                    try requirePad([Field.entry, Field.city], stage: "form")
                    runner.submit(
                        "Fill in the form with name Jordan and city London", settings: settings,
                        expectedTarget: target)
                    while runner.phase.active {
                        try validate()
                        try await Task.sleep(for: .milliseconds(20))
                    }
                    guard case .done = runner.phase else { throw FieldError("Form failed. \(runner.phase)") }
                    try Field.signal("verify-form", directory)
                    try await wait("form")
                    print("PASS  both form fields and Tab")
                } else {
                    try await perform(.type(Field.sample), receipt: "unicode", at: [Field.entry])
                    try await perform(.key("left"), receipt: "key", at: [Field.entry])
                }
                try await perform(
                    .scroll(240, at: normalized(Field.wheel)), receipt: "scroll", at: [Field.wheel])
                try await perform(
                    .drag(normalized(Field.source), normalized(Field.destination)),
                    receipt: "drag", at: [Field.source, Field.destination], vision: true)
                try await perform(
                    .click(normalized(Field.button), count: 1, right: false),
                    receipt: "click", at: [Field.button], vision: true)
            }
            let watchdog = Task {
                while !Task.isCancelled {
                    do {
                        try await Task.sleep(for: .milliseconds(50))
                        try validate()
                    } catch {
                        if !Task.isCancelled { run.cancel() }
                        return
                    }
                }
            }
            desktop.onTakeover = { run.cancel() }
            desktop.onEscape = { run.cancel() }
            desktop.monitor(true)
            defer {
                watchdog.cancel()
                live.stop()
                desktop.monitor(false)
                desktop.onTakeover = nil
                desktop.onEscape = nil
            }
            try await withTaskCancellationHandler {
                try await run.value
                // The watchdog may have cancelled a callback just as it returned.
                guard !run.isCancelled else { throw CancellationError() }
                try validate()
            } onCancel: {
                run.cancel()
            }

            // LaunchServices termination and focus restoration are asynchronous.
            // A following test must not race this pad for keyboard focus.
            watchdog.cancel()
            desktop.monitor(false)
            try Field.signal("stop", directory)
            let closing = ContinuousClock.now + .seconds(4)
            while !app.isTerminated, ContinuousClock.now < closing {
                try await Task.sleep(for: .milliseconds(40))
            }
            guard app.isTerminated else { throw FieldError("The previous test pad is still open.") }
            try await Task.sleep(for: .milliseconds(320))
        }

        private static func normalized(_ point: CGPoint) -> Point {
            Point(Int(point.x), Int(point.y))
        }

        // Between the left edge of the card and the first digit.
        private static func cardSampleX(_ image: CGImage) -> Int {
            let height = min(Double(image.height) * 0.52, Double(image.width) * 0.44)
            return image.width / 2 - Int(height * 0.68)
        }

        private static func marker(in data: Data, card: Bool) throws -> (color: String, resolution: String) {
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
                max(image.width, image.height) <= 900,
                let pixel = image.cropping(
                    to: CGRect(
                        x: card ? cardSampleX(image) : image.width * Int(Field.patch.x) / 1000,
                        y: card ? image.height / 2 : image.height * Int(Field.patch.y) / 1000, width: 1,
                        height: 1)),
                let space = CGColorSpace(name: CGColorSpace.sRGB),
                let canvas = CGContext(
                    data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                    space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
                let rgb = canvas.data?.assumingMemoryBound(to: UInt8.self)
            else { throw FieldError("Invalid live JPEG.") }
            canvas.draw(pixel, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            let difference = Int(rgb[0]) - Int(rgb[1])
            let blue = Int(rgb[2]) - max(Int(rgb[0]), Int(rgb[1])) > 60
            let color = blue ? "blue" : difference > 60 ? "red" : difference < -60 ? "green" : "other"
            return (color, "\(image.width)x\(image.height)")
        }
    }
#endif
