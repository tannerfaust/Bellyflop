import AppKit
import CoreText
import Flight
import ScreenCaptureKit
import Testing

@testable import Desktop

/// No monitors, windows, screenshots or posted input. The Vision test only sees
/// locally rendered type, and input tests inspect unposted Quartz events.
@Suite("Desktop")
struct DesktopTests {
    let left = DisplaySpace(
        id: 2, quartz: CGRect(x: -1920, y: -100, width: 1920, height: 1200),
        appKit: CGRect(x: -1920, y: -20, width: 1920, height: 1200)
    )

    @Test func adjacentDisplayEdgesRemainInside() throws {
        #expect(try left.position(Point(0, 0)) == CGPoint(x: -1920, y: -100))
        #expect(try left.position(Point(500, 500)) == CGPoint(x: -960, y: 500))
        #expect(try left.position(Point(1000, 1000)) == CGPoint(x: -1, y: 1099))
        #expect(throws: DesktopError.coordinate) { try left.position(Point(-1, 600)) }
        #expect(throws: DesktopError.coordinate) { try left.position(Point(300, 1001)) }
        #expect(try left.windowPoint(left.position(Point(500, 250))) == CGPoint(x: -960, y: 880))
    }

    @Test func portraitCaptureDoesNotStretchOrOvershoot() {
        let screen = DisplaySpace(
            id: 3, quartz: CGRect(x: 0, y: -3840, width: 2160, height: 3840), appKit: .zero)
        #expect(screen.captureSize == CGSize(width: 1080, height: 1920))
        #expect(left.captureSize == left.quartz.size)
    }

    @Test func keyboardTargetMustBeOnTheCapturedDisplay() throws {
        let local = CGRect(x: -500, y: 300, width: 120, height: 26)
        let other = CGRect(x: 220, y: 300, width: 120, height: 26)
        let spanning = CGRect(x: -900, y: 10, width: 1800, height: 730)
        try left.verifyKeyboardFocus(element: local, window: spanning)
        #expect(throws: DesktopError.keyboardDisplay) {
            try left.verifyKeyboardFocus(
                element: CGRect(x: -1, y: 160, width: 260, height: 28), window: spanning)
        }
        #expect(throws: DesktopError.keyboardDisplay) {
            try left.verifyKeyboardFocus(
                element: local, window: CGRect(x: -200, y: 100, width: 140, height: 520))
        }
        try left.verifyKeyboardFocus(element: nil, window: spanning)
        try left.verifyKeyboardFocus(element: local, window: nil)
        try left.verifyKeyboardFocus(element: .zero, window: spanning)
        #expect(throws: DesktopError.keyboardDisplay) {
            try left.verifyKeyboardFocus(element: other, window: spanning)
        }
        #expect(throws: DesktopError.keyboardDisplay) {
            try left.verifyKeyboardFocus(element: nil, window: other)
        }
        #expect(throws: DesktopError.keyboardDisplay) {
            try left.verifyKeyboardFocus(element: .zero, window: nil)
        }
        #expect(throws: DesktopError.keyboardDisplay) {
            try left.verifyKeyboardFocus(element: CGRect(x: 0, y: 30, width: 20, height: 20), window: spanning)
        }
    }

    @Test func visionBoxesFlipAndNormalize() {
        #expect(Frame.textCenter(CGRect(x: 0.25, y: 0.7, width: 0.20, height: 0.1)) == Point(350, 250))
        #expect(Frame.textCenter(CGRect(x: -0.02, y: 1.0, width: 0.01, height: 0.1)) == Point(0, 0))
    }

    @Test func syntheticLabelPassesThroughVisionAndFlight() async throws {
        let canvas = try #require(
            CGContext(
                data: nil, width: 1000, height: 500, bitsPerComponent: 8,
                bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        canvas.setFillColor(CGColor(gray: 1, alpha: 1))
        canvas.fill(CGRect(x: 0, y: 0, width: 1000, height: 500))
        let text = NSAttributedString(
            string: "Continue",
            attributes: [
                .font: CTFontCreateWithName("Helvetica" as CFString, 44, nil),
                .foregroundColor: CGColor(gray: 0, alpha: 1),
            ])
        canvas.textPosition = CGPoint(x: 260, y: 360)
        CTLineDraw(CTLineCreateWithAttributedString(text), canvas)
        let image = try #require(canvas.makeImage())
        let labels = try await LabelMap(Frame.recognize(image))
        let matched = try #require(labels.matches("Continue", exact: true).first)
        #expect((310...390).contains(matched.center.x))
        #expect((210...290).contains(matched.center.y))
    }

    @Test func smallLabelsAndStripOverlap() async throws {
        let canvas = try #require(
            CGContext(
                data: nil, width: 1920, height: 1080, bitsPerComponent: 8,
                bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        canvas.setFillColor(CGColor(gray: 1, alpha: 1))
        canvas.fill(CGRect(x: 0, y: 0, width: 1920, height: 1080))
        for (label, y) in [("Window", 990), ("Continue", 526), ("File", 170)] {
            let text = NSAttributedString(
                string: label,
                attributes: [
                    .font: CTFontCreateWithName("Helvetica" as CFString, 19, nil),
                    .foregroundColor: CGColor(gray: 0, alpha: 1),
                ])
            canvas.textPosition = CGPoint(x: 110, y: y)
            CTLineDraw(CTLineCreateWithAttributedString(text), canvas)
        }
        let image = try #require(canvas.makeImage())
        let labels = try await LabelMap(Frame.recognize(image))
        for (label, y) in [("Window", 78), ("Continue", 507), ("File", 836)] {
            let matches = labels.matches(label, exact: true)
            #expect(matches.count == 1)
            let found = try #require(matches.first)
            #expect(abs(found.center.y - y) < 8)
        }
    }

    @Test func onlyTheLatestCompleteFrameCanLeaveTheCache() async throws {
        func pixels(_ width: Int) throws -> CVPixelBuffer {
            var buffer: CVPixelBuffer?
            let status = CVPixelBufferCreate(
                kCFAllocatorDefault, width, 120, kCVPixelFormatType_32BGRA, nil, &buffer)
            #expect(status == kCVReturnSuccess)
            let image = try #require(buffer)
            CVPixelBufferLockBaseAddress(image, [])
            defer { CVPixelBufferUnlockBaseAddress(image, []) }
            let base = try #require(CVPixelBufferGetBaseAddress(image))
            memset(base, 255, CVPixelBufferGetBytesPerRow(image) * CVPixelBufferGetHeight(image))
            return image
        }
        let cache = FrameCache()
        let latest = try pixels(240)
        try cache.supply(pixels(180))
        try cache.supply(latest)
        cache.signal(.idle)
        let frame = try await cache.read(jpeg: true, ocr: false)
        let bytes = try #require(frame.jpeg)
        let source = try #require(CGImageSourceCreateWithData(bytes as CFData, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        #expect(image.width == 240 && image.height == 120)
        #expect(frame.text.isEmpty)
        cache.signal(.blank)
        cache.signal(.complete)
        #expect(cache.beginRefresh(force: true) == nil)
        await #expect(throws: DesktopError.noFrame) { try await cache.read(jpeg: true, ocr: false) }
    }

    @Test @MainActor func appKitRetainsEventMarker() throws {
        let source = try Input()
        let keyboard = try source.keys(KeyPress("cmd+f"))
        let mouse = try source.mouse(.mouseMoved, at: CGPoint(x: 140, y: 330))
        for event in keyboard + [mouse] {
            let bridged = try #require(NSEvent(cgEvent: event))
            #expect(Input.isOurs(bridged.cgEvent))
        }
    }

    @Test func changedClickAndDragTargetsFailClosed() throws {
        let a = Point(180, 200)
        let b = Point(790, 730)
        func screenshot(_ changes: [Point] = [], shade: CGFloat = 0, width: Int = 800) throws -> CGImage {
            let canvas = try #require(
                CGContext(
                    data: nil, width: width, height: 500, bitsPerComponent: 8,
                    bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            canvas.setFillColor(CGColor(gray: 1, alpha: 1))
            canvas.fill(CGRect(x: 0, y: 0, width: width, height: 500))
            canvas.setFillColor(CGColor(gray: shade, alpha: 1))
            for p in changes {
                canvas.fill(CGRect(x: p.x * width / 1000 - 3, y: 500 - p.y / 2 - 4, width: 6, height: 8))
            }
            return try #require(canvas.makeImage())
        }
        let baseline = try screenshot()
        try TargetCheck.verify([a, b], original: baseline, current: screenshot([Point(500, 500)]))
        try TargetCheck.verify([a], original: baseline, current: screenshot([a], shade: 0.995))
        #expect(throws: DesktopError.changed) {
            try TargetCheck.verify([a], original: baseline, current: screenshot([a]))
        }
        #expect(throws: DesktopError.changed) {
            try TargetCheck.verify([a, b], original: baseline, current: screenshot([b]))
        }
        #expect(throws: DesktopError.changed) {
            try TargetCheck.verify([a], original: baseline, current: screenshot(width: 801))
        }
        for edge in [Point(0, 0), Point(1000, 1000)] {
            #expect(throws: DesktopError.changed) {
                try TargetCheck.verify([edge], original: baseline, current: screenshot([edge]))
            }
        }
    }

    @Test @MainActor func aMissingReferenceCannotAuthorizeInput() async {
        let feed = ScreenFeed()
        await #expect(throws: DesktopError.changed) { try await feed.verify([Point(500, 500)], on: left) }
    }

    @Test func protectedCaptureTargetsMatchNamesAndIDs() {
        #expect(AppTarget.protected(name: "Bellyflop", bundleID: nil))
        #expect(AppTarget.protected(name: "Passwords", bundleID: nil))
        #expect(AppTarget.protected(name: "Renamed", bundleID: "com.apple.Terminal"))
        #expect(AppTarget.protected(name: nil, bundleID: "com.apple.SecurityAgent"))
        #expect(!AppTarget.protected(name: "TextEdit", bundleID: "com.apple.TextEdit"))
    }

    @Test func shortcutMappingIsStrict() throws {
        let newWindow = try KeyPress("cmd+shift+n")
        #expect(newWindow.flags == [.maskCommand, .maskShift])
        #expect(newWindow.code == 45)
        #expect(try KeyPress("alt+left") == KeyPress("option+left"))
        #expect(try KeyPress("enter") == KeyPress("return"))
        #expect(try KeyPress("cmd+1").code == 18)
        #expect(throws: (any Error).self) { try KeyPress("cmd+cmd+n") }
        #expect(throws: (any Error).self) { try KeyPress("cmd+n+a") }
        #expect(throws: (any Error).self) { try KeyPress("cmd+foo") }
    }

    @Test func unicodeChunksSurviveQuartzAndProtectSurrogatePairs() throws {
        let input = try Input()
        let text = "123456789012345🌊 Привіт, 世界! 🇺🇦 e\u{301}"
        let chunks = KeyPress.chunks(text)
        #expect(chunks.allSatisfy { $0.count <= 16 })
        var restored = ""
        for chunk in chunks {
            let pair = try input.keys(text: chunk)
            #expect(pair.map(\.type) == [.keyDown, .keyUp])
            #expect(pair.allSatisfy { Input.isOurs($0) })
            var units = [UInt16](repeating: 0, count: 32)
            var length = 0
            pair[0].keyboardGetUnicodeString(
                maxStringLength: 32, actualStringLength: &length, unicodeString: &units)
            restored += String(decoding: units.prefix(length), as: UTF16.self)
        }
        #expect(restored == text)
    }

    @Test func allMouseInputIsTaggedAndScrollSignIsCorrect() throws {
        let input = try Input()
        let target = CGPoint(x: 100, y: 230)
        let right = try input.mouse(.rightMouseDown, at: target, right: true)
        let down = try input.scroll(460, at: target)
        let double = try input.mouse(.leftMouseUp, at: target, count: 2)
        #expect([right, down, double].allSatisfy { Input.isOurs($0) && $0.location == target })
        #expect(!Input.isOurs(nil))
        #expect(right.getIntegerValueField(.mouseEventButtonNumber) == 1)
        #expect(double.getIntegerValueField(.mouseEventClickState) == 2)
        #expect(down.getIntegerValueField(.scrollWheelEventPointDeltaAxis1) == -460)
        #expect(throws: DesktopError.badEvent) { try input.scroll(Int.min, at: .zero) }
    }

    @Test func motionHasNoOvershootAndRespectsPace() {
        let start = CGPoint(x: -890, y: 1024)
        let end = CGPoint(x: 520, y: 22)
        let paths = Pace.allCases.map { Input.path(from: start, to: end, pace: $0) }
        for path in paths {
            #expect(path.last == end)
            #expect(zip(path, path.dropFirst()).allSatisfy { $0.x < $1.x && $0.y > $1.y })
        }
        #expect(paths[0].count > paths[1].count && paths[1].count > paths[2].count)
        #expect(Input.path(from: start, to: start, pace: .fast) == [start])
    }

    @Test func onlyInstalledAppNamesResolve() throws {
        #expect(try AppTarget.application(named: "cAlCuLaTor").lastPathComponent == "Calculator.app")
        #expect(try AppTarget.application(named: "Finder").lastPathComponent == "Finder.app")
        #expect(AppTarget.protected(name: "Renamed", bundleID: "com.apple.Terminal"))
        for name in [
            "TerMinaL.app", "/bin/sh", "unknown://host", "../Finder", "A\nB", "iTerm2", "Script Editor",
        ] {
            #expect(throws: (any Error).self) { try AppTarget.application(named: name) }
        }
    }

    @Test @MainActor func noInputOrRecordingOutsideATask() async throws {
        let desktop = MacDesktop()
        let fake = Observation(app: "Example", pid: 0, displayID: 0)
        await #expect(throws: DesktopError.inactive) { try await desktop.observe(image: true, ocr: true) }
        await #expect(throws: DesktopError.inactive) {
            try await desktop.perform(.type("abc"), on: fake, pace: .fast)
        }
        await #expect(throws: DesktopError.inactive) {
            try await desktop.perform(.open("Calculator"), on: fake, pace: .fast)
        }
    }

    @Test @MainActor func endingAnObservationIsIdempotentAndDoesNotCreateMarks() async {
        let desktop = MacDesktop()
        desktop.endObservation()
        desktop.endObservation()
        #expect(throws: DesktopError.missingMark) { try desktop.removeLastMark() }
        #expect(throws: DesktopError.missingMark) { try desktop.resizeLastMark(larger: true) }
        #expect(throws: DesktopError.missingMark) {
            try desktop.restyleLastMark(color: "white", background: "blue")
        }
        await #expect(throws: DesktopError.inactive) { try await desktop.observe(image: true, ocr: true) }
    }

    @Test @MainActor func partialRestyleKeepsTextPositionAndPreviousChanges() throws {
        let note = Mark(.note, at: Point(97, 855), text: "Try this", color: "red", background: "black")
        let original = try Artwork(note, on: left)
        let recolored = try original.restyled(color: "#02ABCF", background: nil)
        #expect(recolored.color == Palette.parse("#02abcf"))
        #expect(recolored.fill == .black)
        let changed = try recolored.restyled(color: nil, background: "white")
        #expect(changed.bounds == original.bounds && changed.bubble == original.bubble)
        #expect(changed.label.string == note.text)
        #expect(changed.fill == .white && changed.color == recolored.color)
        #expect(
            changed.label.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor == changed.color)
        #expect(throws: DesktopError.invalidColor) { try changed.restyled(color: "mistake", background: nil) }
        #expect(throws: DesktopError.invalidColor) { try changed.restyled(color: nil, background: nil) }
    }

    @Test @MainActor func recoloredShapeKeepsItsGeometryAndOutline() throws {
        let mark = Mark(.circle, at: Point(325, 150), to: Point(670, 880))
        let original = try Artwork(mark, on: left)
        let changed = try original.restyled(color: "yellow", background: "black")
        #expect(changed.outline == .black && changed.color == .systemYellow)
        #expect(changed.kind == .circle)
        #expect(changed.shape?.bounds == original.shape?.bounds)
        #expect(changed.bounds == original.bounds)
        let resized = try changed.resized(larger: false)
        #expect(resized.outline == .black && resized.color == .systemYellow)
    }

    @Test @MainActor func drawingsScaleAroundTheirCenterAndStayInsideTheDisplay() throws {
        for mark in [
            Mark(.circle, at: Point(320, 350), to: Point(640, 650)),
            Mark(.box, at: Point(960, 880), to: Point(890, 725)),
            Mark(.line, at: Point(570, 510), to: Point(430, 490)),
            Mark(.line, at: Point(400, 500), to: Point(600, 500)),
            Mark(.line, at: Point(500, 600), to: Point(500, 400)),
        ] {
            var art = try Artwork(mark, on: left)
            let initial = try #require(art.shape?.bounds)
            for _ in 0..<20 { art = try art.resized(larger: true) }
            let large = try #require(art.shape?.bounds)
            #expect(abs(large.midX - initial.midX) < 0.001 && abs(large.midY - initial.midY) < 0.001)
            #expect(large.minX >= 0 && large.minY >= 0)
            #expect(large.maxX <= left.quartz.width && large.maxY <= left.quartz.height)
            #expect(large.width + large.height > initial.width + initial.height)
            #expect(large.width <= 4 * initial.width + 0.001 && large.height <= 4 * initial.height + 0.001)
            #expect(abs(large.width * initial.height - large.height * initial.width) < 0.01)
            let red = try art.restyled(color: "red", background: nil)
            #expect(red.shape?.bounds == large)
            #expect(!red.bounds.isEmpty)
            for _ in 0..<20 { art = try art.resized(larger: false) }
            let small = try #require(art.shape?.bounds)
            #expect(abs(small.midX - initial.midX) < 0.001 && abs(small.midY - initial.midY) < 0.001)
            #expect(abs(small.width - initial.width / 4) < 0.001)
            #expect(abs(small.height - initial.height / 4) < 0.001)
        }
    }

    @Test @MainActor func drawingsValidateCoordinatesBeforeAnyTransformation() throws {
        #expect(throws: DesktopError.coordinate) {
            try Artwork(Mark(.box, at: Point(-1, 0), to: Point(20, 80)), on: left)
        }
        #expect(throws: DesktopError.coordinate) {
            try Artwork(Mark(.line, at: Point(80, 250), to: Point(1001, 250)), on: left)
        }
        let original = try Artwork(Mark(.circle, at: Point(0, 0)), on: left)
        let clamped = try original.resized(larger: true)
        #expect(original.shape?.bounds == clamped.shape?.bounds)
        let pointer = try Artwork(Mark(.pointer, at: Point(450, 500)), on: left)
        #expect(throws: DesktopError.missingLabel) { try pointer.resized(larger: false) }
    }

    @Test @MainActor func aSingleExplicitColorKeepsTheLabelReadable() throws {
        let original = try Artwork(Mark(.note, at: Point(80, 95), text: "Here"), on: left)
        let blackText = try original.restyled(color: "black", background: nil)
        #expect(blackText.fill == .white)
        let whiteFill = try original.restyled(color: nil, background: "white")
        #expect(
            whiteFill.label.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor == Palette.ink)
    }

    @Test @MainActor func resizedNotesStayBoundedOnTheirOriginalDisplay() throws {
        func fontSize(_ art: Artwork) -> CGFloat? {
            (art.label.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)?.pointSize
        }
        let note = Mark(.note, at: Point(980, 950), text: "Remember this", color: "black", background: "white")
        let original = try Artwork(note, on: left)
        var art = original
        for _ in 0..<20 { art = try art.resized(larger: true) }
        #expect(fontSize(art) == 34)
        #expect(art.bubble.height > original.bubble.height)
        #expect(CGRect(origin: .zero, size: left.quartz.size).contains(art.bubble))
        #expect(art.windowFrame.midX < 0)
        #expect(art.color == .black && art.fill == .white)
        art = try art.restyled(color: "blue", background: nil)
        #expect(fontSize(art) == 34)
        for _ in 0..<20 { art = try art.resized(larger: false) }
        #expect(fontSize(art) == 10)
        #expect(art.color == Palette.blue && art.fill == .white)
        #expect(art.bubble.height < original.bubble.height)
    }

    @Test @MainActor func resizedLabelDoesNotMoveItsArrow() throws {
        let original = try Artwork(Mark(.pointer, at: Point(320, 560), text: "Choose this"), on: left)
        let resized = try original.resized(larger: true)
        #expect(resized.shape?.bounds == original.shape?.bounds)
        #expect(resized.bubble.width > original.bubble.width)
        #expect(resized.label.string == original.label.string)
    }

    @Test @MainActor func overlayFitsNotesAtCornersAndHonorsColors() throws {
        for point in [Point(0, 0), Point(0, 1000), Point(1000, 0), Point(1000, 1000)] {
            let note = Mark(
                .note, at: point, text: "Move this one to the left", color: "#102030", background: "yellow")
            let art = try Artwork(note, on: left)
            #expect(CGRect(origin: .zero, size: left.appKit.size).contains(art.bubble))
            #expect(art.fill == .systemYellow)
            #expect(art.label.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor == art.color)
        }
        #expect(Palette.parse("nonsense") == nil)
        #expect(Palette.contrasting(.white) == Palette.ink)
        #expect(Palette.contrasting(.black) == .white)
    }

    @Test @MainActor func reversedCornersStillProduceVisibleShapes() throws {
        for kind in [Mark.Kind.box, .circle, .line, .pointer] {
            let mark = Mark(kind, at: Point(750, 600), to: Point(250, 400))
            let art = try Artwork(mark, on: left)
            let path = try #require(art.shape)
            #expect(!path.isEmpty)
            #expect(!art.bounds.isEmpty && !art.bounds.isInfinite)
            if kind != .pointer { #expect(path.bounds == CGRect(x: 480, y: 480, width: 960, height: 240)) }
        }
    }
}
