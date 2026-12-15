import CoreImage
import CoreML
import CryptoKit
import Flight
import ScreenCaptureKit
import Vision
import os

/// A stream belongs to one task or Live session on a single display.
/// Clicks and drags additionally require an independent fresh frame.
@MainActor
final class ScreenFeed: LiveFrameFeed {
    private let live: Bool
    private var stream: SCStream?
    private var source: FrameCache?
    private var display: DisplaySpace?
    private var generation = 0
    private var capture: (filter: SCContentFilter, config: SCStreamConfiguration)?
    private var verification: (stream: SCStream, frames: FrameCache)?
    private var excluded = Set<pid_t>()
    private var reference: CGImage?

    init(live: Bool = false) { self.live = live }

    var streamFailed: Bool { source?.invalidated ?? false }

    private static func protectedProcesses() -> Set<pid_t> {
        Set(
            NSWorkspace.shared.runningApplications.compactMap { app in
                AppTarget.protected(name: app.localizedName, bundleID: app.bundleIdentifier)
                    ? app.processIdentifier : nil
            })
    }

    func stop() {
        generation &+= 1
        stopVerification()
        source?.invalidate()
        source = nil
        stream?.stopCapture(completionHandler: nil)
        stream = nil
        display = nil
        capture = nil
        reference = nil
        excluded.removeAll()
    }

    func read(_ screen: DisplaySpace, jpeg: Bool, ocr: Bool) async throws -> Frame {
        guard !live else { throw DesktopError.inactive }
        guard CGPreflightScreenCaptureAccess() else { throw DesktopError.recording }
        reference = nil
        if display != screen || source == nil || excluded != Self.protectedProcesses() {
            stop()
            try await start(on: screen)
        }
        guard let source else { throw CancellationError() }
        let frame = try await source.read(jpeg: jpeg, ocr: ocr)
        try Task.checkCancellation()
        guard source === self.source else { throw CancellationError() }
        guard excluded == Self.protectedProcesses() else {
            stop()
            throw DesktopError.stale
        }
        reference = frame.pixels
        return frame
    }

    // A live feed can produce only JPEGs. It never creates a task observation,
    // retains a click reference, changes displays or restarts itself.
    func startLive(on screen: DisplaySpace) async throws {
        guard live else { throw DesktopError.inactive }
        stop()
        try Task.checkCancellation()
        guard CGPreflightScreenCaptureAccess() else { throw DesktopError.recording }
        try await start(on: screen)
    }

    func latestLive() async throws -> Data? {
        guard live, let source, display != nil else { throw DesktopError.inactive }
        guard excluded == Self.protectedProcesses() else { throw DesktopError.stale }
        refreshIfIdle(source)
        let data = try await source.liveJPEG()
        try Task.checkCancellation()
        guard source === self.source else { throw CancellationError() }
        guard excluded == Self.protectedProcesses() else { throw DesktopError.stale }
        return data
    }

    /// Queue one asynchronous check without blocking Live polling or Stop.
    /// The reply passes through the same scope, age and duplicate checks.
    private func refreshIfIdle(_ source: FrameCache) {
        guard let capture, let request = source.beginRefresh() else { return }
        SCScreenshotManager.captureSampleBuffer(
            contentFilter: capture.filter, configuration: capture.config
        ) { [weak source] sample, error in
            let valid = error == nil && sample?.isValid == true && sample?.dataReadiness == .ready
            #if FIELD_DIAGNOSTICS
                print("Field idle refresh. Received valid sample: \(valid).")
            #endif
            source?.finishRefresh(request, image: valid ? sample?.imageBuffer : nil)
        }
    }

    /// A fresh first frame checks a target even when the original stream
    /// went idle during user review. Use the same rendering and color pipeline
    /// as the observation. Screenshot and stream resampling can differ.
    func verify(_ points: [Point], on screen: DisplaySpace) async throws {
        try Task.checkCancellation()
        guard screen == display, let reference, let capture, let source, source.available,
            CGPreflightScreenCaptureAccess(), excluded == Self.protectedProcesses()
        else { throw DesktopError.changed }
        guard verification == nil else { throw DesktopError.changed }
        let frames = FrameCache()
        let verifier = SCStream(filter: capture.filter, configuration: capture.config, delegate: frames)
        try verifier.addStreamOutput(
            frames, type: .screen,
            sampleHandlerQueue: DispatchQueue(label: "Bellyflop.target", qos: .userInitiated))
        verification = (verifier, frames)
        defer { if verification?.frames === frames { stopVerification() } }
        try await verifier.startCapture()
        guard verification?.frames === frames else {
            try? await verifier.stopCapture()
            throw CancellationError()
        }
        guard let fresh = try await frames.read(jpeg: false, ocr: false).pixels else {
            throw DesktopError.changed
        }
        try Task.checkCancellation()
        guard source === self.source, source.available, reference === self.reference,
            verification?.frames === frames, frames.available,
            CGPreflightScreenCaptureAccess(), excluded == Self.protectedProcesses()
        else { throw DesktopError.changed }
        try TargetCheck.verify(points, original: reference, current: fresh)
    }

    private func stopVerification() {
        verification?.frames.invalidate()
        verification?.stream.stopCapture(completionHandler: nil)
        verification = nil
    }

    private func start(on screen: DisplaySpace) async throws {
        let token = generation
        let protected = Self.protectedProcesses()
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        try Task.checkCancellation()
        guard token == generation else { throw CancellationError() }
        guard let target = content.displays.first(where: { $0.displayID == screen.id }) else {
            throw DesktopError.display
        }

        let blocked = content.applications.filter {
            $0.processID == getpid() || $0.bundleIdentifier == Bundle.main.bundleIdentifier
                || protected.contains($0.processID)
                || AppTarget.protected(name: $0.applicationName, bundleID: $0.bundleIdentifier)
        }
        guard blocked.contains(where: { $0.processID == getpid() }) else { throw DesktopError.unavailable }
        let filter = SCContentFilter(display: target, excludingApplications: blocked, exceptingWindows: [])
        let config = SCStreamConfiguration()
        let size = live ? FrameCache.liveSize(screen.quartz.size) : screen.captureSize
        config.width = Int(size.width)
        config.height = Int(size.height)
        config.minimumFrameInterval = CMTime(value: 1, timescale: live ? 6 : 12)
        config.queueDepth = live ? 3 : 4
        config.pixelFormat = kCVPixelFormatType_32BGRA
        // App and review cursors would move between Live and task snapshots.
        config.showsCursor = false
        config.colorSpaceName = CGColorSpace.sRGB
        config.capturesAudio = false
        config.streamName = live ? "Bellyflop Live" : "Bellyflop"
        let source = FrameCache()
        let stream = SCStream(filter: filter, configuration: config, delegate: source)
        try stream.addStreamOutput(
            source, type: .screen,
            sampleHandlerQueue: DispatchQueue(label: "Bellyflop.frames", qos: .userInitiated))
        self.stream = stream
        self.source = source
        do {
            try await stream.startCapture()
            try Task.checkCancellation()
            guard token == generation else { throw CancellationError() }
            guard protected == Self.protectedProcesses() else { throw DesktopError.stale }
            excluded = protected
            capture = (filter, config)
            display = screen
        } catch {
            // stop() may have raced the asynchronous start.
            if token == generation { stop() } else { try? await stream.stopCapture() }
            throw error
        }
    }
}

package struct Frame: Sendable {
    var jpeg: Data?
    var pixels: CGImage?
    var text: String = ""

    // Vision can spend tens of seconds compiling a detector. Both levels
    // can share a serial queue, so bound each wait as well as the backlog.
    private static let accurateSlots = OSAllocatedUnfairLock(initialState: 1)
    private static let fastSlots = OSAllocatedUnfairLock(initialState: 3)

    // On Intel the first Vision detector can spend several seconds compiling.
    // Don't queue a second detector while the fast request is still warming up.
    #if arch(x86_64)
        private static let firstFastRead = OSAllocatedUnfairLock(initialState: true)
    #endif

    package static func recognize(_ image: CGImage) async throws -> String {
        try Task.checkCancellation()
        var fastTimeout = Duration.milliseconds(1200)
        #if arch(x86_64)
            let cold = firstFastRead.withLock { first in
                defer { first = false }
                return first
            }
            if cold { fastTimeout = .seconds(20) }
        #endif
        if let text = try await read(image, level: .fast, timeout: fastTimeout), !text.isEmpty {
            return text
        }
        if let text = try await read(image, level: .accurate, timeout: .seconds(2)) { return text }
        throw DesktopError.recognitionBusy
    }

    private static func read(_ image: CGImage, level: VNRequestTextRecognitionLevel, timeout: Duration)
        async throws -> String?
    {
        try Task.checkCancellation()
        let slots = level == .accurate ? accurateSlots : fastSlots
        guard
            slots.withLock({ available in
                guard available > 0 else { return false }
                available -= 1
                return true
            })
        else { return nil }
        let (stream, output) = AsyncStream.makeStream(of: String.self)
        let worker = Task.detached(priority: .userInitiated) {
            defer {
                slots.withLock { $0 += 1 }
                output.finish()
            }
            if let text = try? lines(in: image, level: level) { output.yield(text) }
        }
        let deadline = Task {
            try await Task.sleep(for: timeout)
            output.finish()
        }
        defer {
            worker.cancel()
            deadline.cancel()
        }
        for await text in stream {
            try Task.checkCancellation()
            return text
        }
        try Task.checkCancellation()
        return nil
    }

    private static func lines(in image: CGImage, level: VNRequestTextRecognitionLevel) throws -> String {
        // Large desktop images can cause Vision to miss small interface text.
        // Overlap horizontal strips so labels on a seam stay intact. Only the
        // strip containing the center reports a given label.
        let height = image.height
        let strips = max(1, (height + 639) / 640)
        var lines: [String] = []
        for i in 0..<strips {
            try Task.checkCancellation()
            let lo = height * i / strips
            let hi = height * (i + 1) / strips
            let y = max(0, lo - 36)
            let extent = CGRect(x: 0, y: y, width: image.width, height: min(height, hi + 36) - y)
            guard let strip = image.cropping(to: extent) else { throw DesktopError.noFrame }

            let labels = try autoreleasepool { try detect(strip, level: level) }
            for (label, local) in labels {
                let center = textCenter(local, strip: extent, height: CGFloat(height))
                guard center.y >= lo * 1000 / height, i == strips - 1 || center.y < hi * 1000 / height else {
                    continue
                }
                lines.append("[\(center.x),\(center.y)] \(label)")
            }
        }
        return lines.joined(separator: "\n")
    }

    private static func detect(_ image: CGImage, level: VNRequestTextRecognitionLevel) throws -> [(
        String, CGRect
    )] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = level
        request.automaticallyDetectsLanguage = level == .accurate
        request.usesLanguageCorrection = false
        request.minimumTextHeight = 0.006
        // Intel hosts, including VMs, may have no usable Metal device.
        // Leave the fast path to Vision on Apple silicon.
        #if arch(x86_64)
            let preferCPU = true
        #else
            let preferCPU = level == .accurate
        #endif
        if preferCPU, let devices = try? request.supportedComputeStageDevices[.main] {
            for case .cpu(let cpu) in devices {
                request.setComputeDevice(.cpu(cpu), for: .main)
                break
            }
        }
        try VNImageRequestHandler(cgImage: image).perform([request])
        return (request.results ?? []).compactMap { observation in
            guard let line = observation.topCandidates(1).first else { return nil }
            return (line.string, observation.boundingBox)
        }
    }

    static func textCenter(
        _ box: CGRect, strip: CGRect = CGRect(x: 0, y: 0, width: 1, height: 1),
        height: CGFloat = 1
    ) -> Point {
        func normalize(_ value: CGFloat) -> Int { Int((min(1, max(0, value)) * 1000).rounded()) }
        // Vision's origin is bottom left in its own strip.
        let centerY = strip.minY + (1 - box.midY) * strip.height
        return Point(normalize(box.midX), normalize(centerY / height))
    }
}

/// ScreenCaptureKit owns the writer queue. Readers retain an immutable buffer
/// under the lock, then do all conversion and Vision work off the main actor.
final class FrameCache: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var latest: CVPixelBuffer?
    private var timestamp = -Double.infinity
    private var lastJPEG: SHA256.Digest?
    private var stopped = false
    private var lastRefresh: TimeInterval
    private var refreshing = false
    private let context: CIContext
    private let clock: @Sendable () -> TimeInterval

    init(softwareRenderer: Bool = false, clock: @escaping @Sendable () -> TimeInterval = { FrameCache.now }) {
        self.clock = clock
        lastRefresh = clock()
        var options: [CIContextOption: Any] = [.cacheIntermediates: false]
        if softwareRenderer { options[.useSoftwareRenderer] = true }
        context = CIContext(options: options)
        super.init()
    }

    var available: Bool { lock.withLock { !stopped && latest != nil } }
    var invalidated: Bool { lock.withLock { stopped || timedOut } }

    // The session watchdog also checks this while the provider is busy.
    private var timedOut: Bool { refreshing && clock() - lastRefresh > 2.5 }

    /// A lost update on an otherwise still desktop can leave a stream idle
    /// indefinitely. Permit one filtered refresh only after two quiet seconds.
    func beginRefresh() -> TimeInterval? {
        lock.withLock {
            let now = clock()
            guard !stopped, !refreshing, latest == nil, now >= max(timestamp, lastRefresh) + 2 else {
                return nil
            }
            refreshing = true
            lastRefresh = now
            return now
        }
    }

    func finishRefresh(_ request: TimeInterval, image: CVPixelBuffer?) {
        lock.withLock {
            guard !stopped, refreshing, request == lastRefresh else { return }
            defer { refreshing = false }
            // A more recent stream frame always wins, even if consumed already.
            guard timestamp < request else { return }
            guard !timedOut, let image else {
                stopped = true
                latest = nil
                lastJPEG = nil
                return
            }
            latest = image
            timestamp = request
        }
    }

    func invalidate() {
        lock.withLock {
            latest = nil
            lastJPEG = nil
            stopped = true
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) { invalidate() }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sample.isValid,
            let info = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false)
                as? [[SCStreamFrameInfo: Any]],
            let raw = info.first?[.status] as? Int, let status = SCFrameStatus(rawValue: raw)
        else { return }
        #if FIELD_DIAGNOSTICS
            // Only the standalone field binary can simulate a stuck stream.
            if status == .complete, ProcessInfo.processInfo.environment["BELLYFLOP_FIELD_FREEZE"] == "1",
                lock.withLock({ lastJPEG != nil })
            {
                return
            }
        #endif
        let ticks = info.first?[.displayTime] as? UInt64
        let presented = ticks.flatMap { $0 == 0 ? nil : CMClockMakeHostTimeFromSystemUnits($0).seconds }
        accept(status, image: sample.imageBuffer, at: presented)
    }

    static var now: TimeInterval { CMClockGetTime(CMClockGetHostTimeClock()).seconds }

    func accept(_ status: SCFrameStatus, image: CVPixelBuffer?, at time: TimeInterval? = nil) {
        switch status {
        case .complete:
            let now = clock()
            let presented = time ?? now
            lock.withLock {
                guard !stopped, presented.isFinite, presented > timestamp, presented <= now + 0.1
                else { return }
                timestamp = presented
                latest = image
            }
        case .idle, .started: break
        case .stopped, .suspended, .blank: invalidate()
        @unknown default: invalidate()
        }
    }

    static func liveSize(_ size: CGSize) -> CGSize {
        let scale = min(1, 896 / max(1, size.width, size.height))
        return CGSize(
            width: max(1, (size.width * scale).rounded()),
            height: max(1, (size.height * scale).rounded()))
    }

    /// Consume the latest complete image once, without a frame queue. Idle
    /// deliveries, replaced frames and previously sent pixels cost no network.
    func liveJPEG() async throws -> Data? {
        try Task.checkCancellation()
        let (buffer, time) = try lock.withLock {
            guard !stopped, !timedOut else { throw DesktopError.noFrame }
            defer { latest = nil }
            return (latest, timestamp)
        }
        guard let buffer, clock() - time <= 2.5 else { return nil }
        var image = CIImage(cvPixelBuffer: buffer)
        let size = Self.liveSize(image.extent.size)
        if image.extent.size != size {
            image = image.transformed(
                by: CGAffineTransform(
                    scaleX: size.width / image.extent.width, y: size.height / image.extent.height
                )
            ).cropped(to: CGRect(origin: .zero, size: size))
        }
        let data = try encode(image, quality: 0.70)
        guard data.count <= 1_000_000 else { throw DesktopError.noFrame }
        let digest = SHA256.hash(data: data)
        try Task.checkCancellation()
        return try lock.withLock {
            guard !stopped else { throw DesktopError.noFrame }
            guard timestamp == time, clock() - time <= 2.5, digest != lastJPEG else { return nil }
            lastJPEG = digest
            return data
        }
    }

    private func encode(_ image: CIImage, quality: Double) throws -> Data {
        let key = CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
            let data = context.jpegRepresentation(of: image, colorSpace: space, options: [key: quality])
        else { throw DesktopError.noFrame }
        return data
    }

    func read(jpeg: Bool, ocr: Bool) async throws -> Frame {
        let deadline = ContinuousClock.now + .seconds(3)
        while ContinuousClock.now < deadline {
            try Task.checkCancellation()
            let buffer = try lock.withLock {
                if stopped { throw DesktopError.noFrame }
                return latest
            }
            if let buffer {
                let image = CIImage(cvPixelBuffer: buffer)
                guard let cg = context.createCGImage(image, from: image.extent) else {
                    throw DesktopError.noFrame
                }
                var frame = Frame(pixels: cg)
                if jpeg { frame.jpeg = try encode(image, quality: 0.8) }
                if ocr { frame.text = try await Frame.recognize(cg) }
                guard !lock.withLock({ stopped }) else { throw DesktopError.noFrame }
                return frame
            }
            try await Task.sleep(for: .milliseconds(16))
        }
        throw DesktopError.noFrame
    }
}
