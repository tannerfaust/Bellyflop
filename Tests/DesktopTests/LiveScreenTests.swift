import AppKit
import Flight
import ImageIO
import ScreenCaptureKit
import Testing
import os

@testable import Desktop

extension FrameCache {
    /// Complete a real pending request with a locally generated picture.
    func supply(_ image: CVPixelBuffer) throws {
        signal(.complete)
        let request = try #require(beginRefresh(force: true))
        finishRefresh(request, picture: CIImage(cvPixelBuffer: image))
    }
}

/// Only in-memory frames and fake scope state. Never invokes TCC, ScreenCaptureKit
/// capture, Accessibility, the window server or input delivery.
@Suite("Live desktop")
struct LiveScreenTests {
    private func pixels(_ width: Int, _ height: Int, color: UInt8 = 255) throws -> CVPixelBuffer {
        var value: CVPixelBuffer?
        let result = CVPixelBufferCreate(
            kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA, nil, &value)
        try #require(result == kCVReturnSuccess)
        let image = try #require(value)
        try #require(CVPixelBufferLockBaseAddress(image, []) == kCVReturnSuccess)
        defer { CVPixelBufferUnlockBaseAddress(image, []) }
        let bytes = try #require(CVPixelBufferGetBaseAddress(image))
        let stride = CVPixelBufferGetBytesPerRow(image)
        memset(bytes, 255, stride * height)
        if color != 255 {
            let channels = bytes.assumingMemoryBound(to: UInt8.self)
            for row in 0..<height {
                for column in 0..<width { channels[row * stride + 4 * column + 2] = color }
            }
        }
        return image
    }

    private func decode(_ data: Data?) throws -> CGImage {
        let jpeg = try #require(data)
        let source = try #require(CGImageSourceCreateWithData(jpeg as CFData, nil))
        #expect(CGImageSourceGetType(source) as String? == "public.jpeg")
        return try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
    }

    @Test func keepsOnlyTheLatestDistinctCompleteFrame() async throws {
        let cache = FrameCache()
        let tall = try pixels(1000, 1600)
        let wide = try pixels(1600, 1000)
        let now = FrameCache.now
        cache.signal(.complete, at: now - 1)
        cache.signal(.complete, at: now)
        cache.signal(.idle)
        cache.signal(.started)
        let refresh = try #require(cache.beginRefresh())
        #expect(!refresh.idle)
        cache.signal(.complete, at: now - 0.2)
        cache.finishRefresh(refresh, picture: CIImage(cvPixelBuffer: wide))
        let first = try decode(await cache.liveJPEG())
        #expect(first.width == 896 && first.height == 560)
        #expect(cache.beginRefresh() == nil)
        #expect(try await cache.liveJPEG() == nil)
        try cache.supply(wide)
        #expect(try await cache.liveJPEG() == nil)
        try cache.supply(tall)
        let second = try decode(await cache.liveJPEG())
        #expect(second.width == 560 && second.height == 896)
        #expect(!cache.available)
    }

    @Test func staleMissingAndFutureFramesCannotEscapeOrBlockNewFrames() async throws {
        let cache = FrameCache()
        let frame = try pixels(240, 120)
        for invalid in [Double.nan, .infinity, FrameCache.now + 10, FrameCache.now - 3] {
            cache.signal(.complete, at: invalid)
            #expect(cache.beginRefresh() == nil)
            #expect(try await cache.liveJPEG() == nil)
        }
        cache.signal(.idle)
        #expect(cache.beginRefresh() == nil)
        try cache.supply(frame)
        let recovered = try decode(await cache.liveJPEG())
        #expect(recovered.width == 240 && recovered.height == 120)
    }

    private struct TestClock: Sendable {
        private let value = OSAllocatedUnfairLock(initialState: 0.0)
        func now() -> TimeInterval { value.withLock { $0 } }
        func advance(_ seconds: TimeInterval) { value.withLock { $0 += seconds } }
    }

    @Test func idleRefreshRecoversAMissedChangeWithoutResendingIdenticalPixels() async throws {
        let clock = TestClock()
        let cache = FrameCache(clock: clock.now)
        let white = try pixels(896, 504)
        let blue = try pixels(896, 504, color: 0)
        try cache.supply(white)
        clock.advance(2.1)
        #expect(cache.beginRefresh() == nil)
        let before = try #require(await cache.liveJPEG())
        cache.signal(.idle)
        let request = try #require(cache.beginRefresh())
        #expect(cache.beginRefresh() == nil)
        cache.finishRefresh(request, picture: CIImage(cvPixelBuffer: blue))
        let after = try #require(await cache.liveJPEG())
        #expect(before != after)
        #expect(cache.beginRefresh() == nil)
        clock.advance(2)
        cache.finishRefresh(try #require(cache.beginRefresh()), picture: CIImage(cvPixelBuffer: blue))
        #expect(try await cache.liveJPEG() == nil)
        clock.advance(0.2)
        try cache.supply(blue)
        #expect(try await cache.liveJPEG() == nil)
    }

    @Test func idleRefreshCannotReplaceANewerFrameOrReviveStoppedCapture() async throws {
        let clock = TestClock()
        let white = try pixels(240, 180)
        let blue = try pixels(256, 144, color: 0)
        let cache = FrameCache(clock: clock.now)
        clock.advance(2)
        let request = try #require(cache.beginRefresh())
        #expect(request.idle)
        clock.advance(0.1)
        cache.signal(.complete)
        #expect(cache.beginRefresh() == nil)
        cache.finishRefresh(request, picture: CIImage(cvPixelBuffer: white))
        #expect(try decode(await cache.liveJPEG()).width == 240)
        let next = try #require(cache.beginRefresh())
        #expect(!next.idle)
        cache.finishRefresh(next, picture: CIImage(cvPixelBuffer: blue))
        cache.finishRefresh(request, picture: CIImage(cvPixelBuffer: white))
        #expect(try decode(await cache.liveJPEG()).width == 256)
        clock.advance(2.1)
        let pending = try #require(cache.beginRefresh())
        cache.invalidate()
        cache.finishRefresh(pending, picture: CIImage(cvPixelBuffer: blue))
        #expect(!cache.available && cache.beginRefresh() == nil)
        await #expect(throws: DesktopError.noFrame) { try await cache.liveJPEG() }
    }

    @Test func lateIdleImageFailsAtTheChangedEndpointUntilTheNextPoll() async throws {
        let clock = TestClock()
        let live = FrameCache(softwareRenderer: true, clock: clock.now)
        let task = FrameCache(softwareRenderer: true, clock: clock.now)
        let original = CIImage(cvPixelBuffer: try pixels(320, 180))
        let changed = CIImage(cvPixelBuffer: try pixels(320, 180, color: 0))
            .cropped(to: CGRect(x: 160, y: 0, width: 160, height: 180))
            .composited(over: original)
        let start = Point(250, 500)
        let end = Point(750, 500)

        clock.advance(2)
        let idle = try #require(live.beginRefresh())
        #expect(idle.idle)
        clock.advance(0.1)
        live.signal(.complete)
        live.finishRefresh(idle, picture: original)
        let first = try #require(await live.liveJPEG())

        // An independent task snapshot already sees the new right-hand target.
        let check = try #require(task.beginRefresh(force: true))
        task.finishRefresh(check, picture: changed)
        let current = try #require(await task.read(jpeg: true, ocr: false).jpeg)
        try TargetCheck.verifyLive([start], live: first, current: current)
        #expect(throws: DesktopError.changed) {
            try TargetCheck.verifyLive([start, end], live: first, current: current)
        }

        let next = try #require(live.beginRefresh())
        #expect(!next.idle)
        live.finishRefresh(idle, picture: original)
        #expect(!live.available)
        live.finishRefresh(next, picture: changed)
        let latest = try #require(await live.liveJPEG())
        try TargetCheck.verifyLive([start, end], live: latest, current: current)
        #expect(live.beginRefresh() == nil)
    }

    @Test func continuousActivityCoalescesWhileOnePictureIsPending() async throws {
        let clock = TestClock()
        let cache = FrameCache(clock: clock.now)
        let sample = CIImage(cvPixelBuffer: try pixels(180, 120))
        cache.signal(.complete)
        let one = try #require(cache.beginRefresh())
        for _ in 0..<12 {
            clock.advance(0.1)
            cache.signal(.complete)
            #expect(cache.beginRefresh() == nil)
        }
        cache.finishRefresh(one, picture: sample)
        #expect(try await cache.liveJPEG() != nil)
        let two = try #require(cache.beginRefresh())
        #expect(!two.idle)
        cache.finishRefresh(two, picture: sample)
        #expect(try await cache.liveJPEG() == nil)
        #expect(cache.beginRefresh() == nil)
        clock.advance(2)
        let quiet = try #require(cache.beginRefresh())
        #expect(quiet.idle)
        cache.finishRefresh(quiet, picture: sample)
        #expect(try await cache.liveJPEG() == nil)
    }

    @Test func cancelledSnapshotCannotReturnPixelsOrBlockShutdown() async throws {
        let cache = FrameCache()
        let outstanding = try #require(cache.beginRefresh(force: true))
        let read = Task { try await cache.liveJPEG() }
        try await Task.sleep(for: .milliseconds(35))
        read.cancel()
        await #expect(throws: CancellationError.self) { try await read.value }
        cache.invalidate()
        cache.finishRefresh(outstanding, picture: CIImage(cvPixelBuffer: try pixels(128, 180)))
        #expect(!cache.available)
        #expect(cache.beginRefresh(force: true) == nil)
        await #expect(throws: DesktopError.noFrame) { try await cache.read(jpeg: true, ocr: false) }
    }

    @Test func failedOrStalledRefreshEndsCapture() async throws {
        let clock = TestClock()
        let cache = FrameCache(clock: clock.now)
        let overdue = FrameCache(clock: clock.now)
        clock.advance(2)
        let request = try #require(cache.beginRefresh())
        cache.finishRefresh(request, picture: nil)
        #expect(cache.invalidated)
        await #expect(throws: DesktopError.noFrame) { try await cache.liveJPEG() }
        _ = try #require(overdue.beginRefresh())
        clock.advance(3)
        #expect(overdue.invalidated)
        await #expect(throws: DesktopError.noFrame) { try await overdue.liveJPEG() }
    }

    @Test func terminalFrameStatusesClearCurrentAndQueuedContent() async throws {
        for status: SCFrameStatus in [.blank, .stopped, .suspended] {
            let cache = FrameCache()
            let sample = try pixels(128, 180)
            try cache.supply(sample)
            cache.signal(status)
            cache.signal(.complete)
            #expect(cache.beginRefresh(force: true) == nil)
            #expect(cache.invalidated && !cache.available)
            await #expect(throws: DesktopError.noFrame) { try await cache.liveJPEG() }
        }
    }

    @Test func sustainedChangesAreSampledWithoutHistory() async throws {
        let cache = FrameCache()
        let white = try pixels(896, 504)
        let blue = try pixels(896, 504, color: 0)
        try cache.supply(white)
        let initial = try #require(await cache.liveJPEG())
        var previous = initial
        for i in 0..<16 {
            try cache.supply(i.isMultiple(of: 2) ? blue : white)
            let current = try #require(await cache.liveJPEG())
            #expect(current != previous)
            #expect(current.count <= 1_000_000)
            #expect(!cache.available)
            previous = current
        }
        #expect(previous == initial)
    }

    @MainActor
    private final class Source: LiveFrameFeed {
        var starts = 0
        var active = false
        var streamFailed = false
        var permission = true
        var onRead: (() async -> Void)?
        var onStart: (() async -> Void)?
        var scope = LiveScope(
            pid: 999_999,
            display: DisplaySpace(id: 7, quartz: CGRect(x: 0, y: 0, width: 1920, height: 1080), appKit: .zero),
            name: "Test", bundleID: nil, secure: false)
        let target = VoiceTarget(pid: 999_999, displayID: 7)
        func current() throws -> LiveScope {
            guard permission else { throw DesktopError.recording }
            return scope
        }
        func startLive(on screen: DisplaySpace) async throws {
            starts += 1
            active = true
            await onStart?()
        }
        func latestLive() async throws -> Data? {
            await onRead?()
            return Data([12])
        }
        func stop() { active = false }
    }

    @Test @MainActor func feedsCannotCrossModes() async throws {
        let screen = Source().scope.display
        let live = ScreenFeed(live: true)
        let task = ScreenFeed()
        await #expect(throws: DesktopError.inactive) { try await live.read(screen, jpeg: true, ocr: false) }
        await #expect(throws: DesktopError.inactive) { try await task.startLive(on: screen) }
        await #expect(throws: DesktopError.inactive) { try await task.latestLive() }
        await #expect(throws: DesktopError.changed) { try await live.verify([Point(30, 30)], on: screen) }
    }

    @Test @MainActor func staleDisplayProtectedSecureAndOwnProcessesCannotStart() async throws {
        let source = Source()
        let screen = LiveScreenSource(feed: source, current: source.current)
        let valid = source.scope
        for (change, expected): ((inout LiveScope) -> Void, DesktopError) in [
            ({ $0.pid = getpid() }, .protectedApp),
            ({ $0.pid = 1 }, .stale),
            ({ $0.name = "Terminal" }, .protectedApp),
            ({ $0.bundleID = "com.apple.Passwords" }, .protectedApp),
            ({ $0.secure = true }, .secure),
            ({ $0.display = DisplaySpace(id: 8, quartz: .zero, appKit: .zero) }, .display),
        ] {
            source.scope = valid
            change(&source.scope)
            await #expect(throws: expected) { try await screen.start(on: source.target) }
            #expect(!source.active)
        }
        source.permission = false
        await #expect(throws: DesktopError.recording) { try await screen.start(on: source.target) }
        #expect(source.starts == 0)
    }

    @Test @MainActor func scopeIsRecheckedAfterStartupAndEachEncoding() async throws {
        let source = Source()
        let screen = LiveScreenSource(feed: source, current: source.current)
        var notices: [String] = []
        screen.onInvalidated = { notices.append($0) }
        source.onStart = { [weak source] in source?.scope.secure = true }
        await #expect(throws: DesktopError.secure) { try await screen.start(on: source.target) }
        #expect(!source.active)
        source.onStart = nil
        source.scope.secure = false
        try await screen.start(on: source.target)
        #expect(try await screen.latest() == Data([12]))
        source.onRead = { [weak source] in
            source?.scope.display = DisplaySpace(id: 7, quartz: .zero, appKit: .zero)
        }
        await #expect(throws: DesktopError.display) { try await screen.latest() }
        #expect(!source.active && notices.isEmpty)
        #expect(try await screen.latest() == nil)
        try await screen.start(on: source.target)
        source.permission = false
        await #expect(throws: DesktopError.recording) { try await screen.latest() }
        #expect(!source.active)
        #expect(source.starts == 3 && notices.isEmpty)
    }

    @Test @MainActor func streamFailureDuringReadDiscardsTheReturnedFrame() async throws {
        let source = Source()
        let screen = LiveScreenSource(feed: source, current: source.current)
        defer { screen.stop() }
        try await screen.start(on: source.target)
        #expect(try await screen.latest() == Data([12]))

        // The stream can fail after encoding, before the caller receives the bytes.
        source.onRead = { [weak source] in source?.streamFailed = true }
        await #expect(throws: DesktopError.noFrame) { try await screen.latest() }
        #expect(!source.active)
    }

    @Test @MainActor func watchdogEndsAStalledSessionAndReportsExactlyOnce() async throws {
        let source = Source()
        let screen = LiveScreenSource(feed: source, current: source.current)
        var notices: [String] = []
        screen.onInvalidated = { notices.append($0) }
        try await screen.start(on: source.target)
        source.streamFailed = true
        let limit = ContinuousClock.now + .seconds(2)
        while notices.isEmpty, ContinuousClock.now < limit { try await Task.sleep(for: .milliseconds(40)) }
        #expect(!source.active && notices == [DesktopError.noFrame.localizedDescription])
        await #expect(throws: DesktopError.noFrame) { try await screen.latest() }
        screen.stop()
        #expect(notices.count == 1)
        #expect(try await screen.latest() == nil)
    }

    @Test @MainActor func restartDropsOldResultsWithoutStoppingTheNewStream() async throws {
        let source = Source()
        let screen = LiveScreenSource(feed: source, current: source.current)
        try await screen.start(on: source.target)
        var pending: CheckedContinuation<Void, Never>?
        source.onRead = { await withCheckedContinuation { pending = $0 } }
        let first = Task { try await screen.latest() }
        let deadline = ContinuousClock.now + .seconds(2)
        while pending == nil, ContinuousClock.now < deadline { await Task.yield() }
        try #require(pending != nil)
        #expect(try await screen.latest() == nil)
        screen.stop()
        source.onRead = nil
        try await screen.start(on: source.target)
        pending?.resume()
        await #expect(throws: CancellationError.self) { try await first.value }
        #expect(try await screen.latest() == Data([12]))
        #expect(source.active && source.starts == 2)
        screen.stop()
        #expect(!source.active)
    }

    @Test @MainActor func cancellationReleasesCaptureEvenWhileReading() async throws {
        let source = Source()
        let screen = LiveScreenSource(feed: source, current: source.current)
        try await screen.start(on: source.target)
        var pending: CheckedContinuation<Void, Never>?
        source.onRead = { await withCheckedContinuation { pending = $0 } }
        let read = Task { try await screen.latest() }
        let deadline = ContinuousClock.now + .seconds(2)
        while pending == nil, ContinuousClock.now < deadline { await Task.yield() }
        try #require(pending != nil)
        read.cancel()
        let limit = ContinuousClock.now + .seconds(2)
        while source.active, ContinuousClock.now < limit { await Task.yield() }
        #expect(!source.active)
        pending?.resume()
        await #expect(throws: CancellationError.self) { try await read.value }
    }
}

extension LiveScreenTests {
    /// Two buttons drawn at normalized positions on differently scaled desktop
    /// captures. The labels can change independently and the rest stays put.
    private func scene(
        width: Int = 896, height: Int = 504, first: String = "Open", last: String = "Drop",
        quality: Double = 0.70, type: String = "public.jpeg"
    ) throws -> Data {
        let canvas = try #require(
            CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        canvas.scaleBy(x: CGFloat(width) / 1600, y: CGFloat(height) / 900)
        canvas.setFillColor(CGColor(gray: 0.92, alpha: 1))
        canvas.fill(CGRect(x: 0, y: 0, width: 1600, height: 900))
        for (label, x, y) in [(first, 400.0, 720.0), (last, 1200.0, 180.0)] {
            canvas.setFillColor(CGColor(red: 0.15, green: 0.3, blue: 0.8, alpha: 1))
            canvas.fill(CGRect(x: x - 70, y: y - 22, width: 140, height: 44))
            let text = NSAttributedString(
                string: label,
                attributes: [
                    .font: CTFontCreateWithName("Helvetica" as CFString, 21, nil),
                    .foregroundColor: CGColor(gray: 1, alpha: 1),
                ])
            canvas.textPosition = CGPoint(x: x - 25, y: y - 7)
            CTLineDraw(CTLineCreateWithAttributedString(text), canvas)
        }
        let image = try #require(canvas.makeImage())
        let bytes = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(bytes, type as CFString, 1, nil))
        CGImageDestinationAddImage(
            destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        try #require(CGImageDestinationFinalize(destination))
        return bytes as Data
    }

    @Test @MainActor func lossyLiveAndTaskFramesAgreeAtBothEndpoints() throws {
        let live = try scene()
        let task = try scene(width: 1920, height: 1080, quality: 0.80)
        let controller = MacDesktop()
        let view = Observation(app: "Test", pid: 12, displayID: 15, jpeg: task)
        let a = Point(250, 200)
        let b = Point(750, 800)
        try controller.validateLive(.drag(a, b), against: live, on: view)
        try controller.validateLive(.scroll(300, at: a), against: live, on: view)
        try controller.validateLive(.move(Point(1000, 0)), against: live, on: view)
        let changed = try scene(width: 1920, height: 1080, last: "Erase", quality: 0.80)
        let after = Observation(app: "Test", pid: 12, displayID: 15, jpeg: changed)
        try controller.validateLive(.click(a, count: 1, right: false), against: live, on: after)
        for action: Action in [
            .drag(a, b), .drag(b, a), .scroll(200, at: b), .move(b), .click(b, count: 1, right: false),
        ] {
            #expect(throws: DesktopError.changed) {
                try controller.validateLive(action, against: live, on: after)
            }
        }
    }

    @Test @MainActor func guideRejectsMarksPointingAtAChangedLabel() throws {
        let controller = MacDesktop()
        let live = try scene()
        let same = try scene(width: 1920, height: 1080, quality: 0.80)
        let changed = try scene(width: 1920, height: 1080, last: "Erase", quality: 0.80)
        let before = Observation(app: "Test", pid: 12, displayID: 15, jpeg: same)
        let after = Observation(app: "Test", pid: 12, displayID: 15, jpeg: changed)
        let first = Mark(.pointer, at: Point(250, 200))
        let last = Mark(.pointer, at: Point(750, 800))
        let box = Mark(.box, at: Point(650, 700), to: Point(850, 900))
        let line = Mark(.line, at: first.start, to: last.start)
        try controller.validateLive(.mark(first), against: live, on: after)
        for action: Action in [
            .mark(last), .mark(box), .mark(line), .sketch([first, last], caption: "Look here"),
        ] {
            try controller.validateLive(action, against: live, on: before)
            #expect(throws: DesktopError.changed) {
                try controller.validateLive(action, against: live, on: after)
            }
        }
    }

    @Test @MainActor func malformedLiveImagesAndUnsafeObservationsFailClosed() throws {
        let image = try scene()
        let controller = MacDesktop()
        let view = Observation(app: "Test", pid: 12, displayID: 15, jpeg: image)
        let action = Action.move(Point(250, 200))
        let malformed = [
            Data(), Data(repeating: 0, count: 1_000_001), Data(image.prefix(40)),
            try scene(width: 905), try scene(height: 60), try scene(height: 680),
            try scene(type: "public.png"),
        ]
        for bytes in malformed {
            #expect(throws: DesktopError.changed) {
                try controller.validateLive(action, against: bytes, on: view)
            }
        }
        let secure = Observation(app: "Test", pid: 12, displayID: 15, jpeg: image, secure: true)
        let empty = Observation(app: "Test", pid: 12, displayID: 15)
        #expect(throws: DesktopError.secure) { try controller.validateLive(action, against: image, on: secure) }
        #expect(throws: DesktopError.changed) { try controller.validateLive(action, against: image, on: empty) }
        #expect(throws: DesktopError.changed) {
            try controller.validateLive(.scroll(120, at: nil), against: image, on: view)
        }
        #expect(throws: (any Error).self) {
            try controller.validateLive(.drag(Point(20, 40), Point(15, 1001)), against: image, on: view)
        }
        #expect(throws: DesktopError.changed) {
            try TargetCheck.verifyLive([], live: image, current: image)
        }
        #expect(throws: DesktopError.coordinate) {
            try TargetCheck.verifyLive([Point(-1, 0)], live: image, current: image)
        }
    }
}

extension LiveScreenTests {
    // Limit the simultaneous footprint of software and hardware renderers on hosted Macs.
    @Test(.serialized, arguments: [true, false], [982, 945, 1010, 850])
    func comparesBothProductionEncodersOnANonIntegerDisplayScale(software: Bool, screenHeight: Int) async throws
    {
        let task = FrameCache(softwareRenderer: software)
        let live = FrameCache(softwareRenderer: software)
        let display = DisplaySpace(
            id: 4, quartz: CGRect(x: 0, y: 0, width: 1512, height: screenHeight), appKit: .zero)
        let width = Int(display.captureSize.width)
        let height = Int(display.captureSize.height)
        func render(_ text: String) throws -> CVPixelBuffer {
            let buffer = try pixels(width, height)
            try #require(CVPixelBufferLockBaseAddress(buffer, []) == kCVReturnSuccess)
            defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
            let base = try #require(CVPixelBufferGetBaseAddress(buffer))
            let context = try #require(
                CGContext(
                    data: base, width: width, height: height, bitsPerComponent: 8,
                    bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue
                        | CGImageAlphaInfo.premultipliedFirst.rawValue))
            let original = try decode(scene(width: width, height: height, last: text, quality: 0.98))
            context.draw(original, in: CGRect(x: 0, y: 0, width: width, height: height))
            return buffer
        }
        let same = try render("Drop")
        try live.supply(same)
        try task.supply(same)
        let small = try #require(await live.liveJPEG())
        let initial = try #require(await task.read(jpeg: true, ocr: false).jpeg)
        let first = Point(250, 200)
        let last = Point(750, 800)
        try TargetCheck.verifyLive([first, last], live: small, current: initial)
        try task.supply(render("Remove"))
        let changed = try #require(await task.read(jpeg: true, ocr: false).jpeg)
        try TargetCheck.verifyLive([first], live: small, current: changed)
        #expect(throws: DesktopError.changed) {
            try TargetCheck.verifyLive([last], live: small, current: changed)
        }
    }
}
