import CoreImage
import CoreML
import Flight
import ScreenCaptureKit
import Vision
import os

/// A stream is scoped to one task and one display. Pulling a frame does not
/// activate capture again until the display changes or the task ends.
@MainActor
final class ScreenFeed {
    private var stream: SCStream?
    private var source: FrameCache?
    private var display: DisplaySpace?
    private var generation = 0
    private var capture: (filter: SCContentFilter, config: SCStreamConfiguration)?
    private var excluded = Set<pid_t>()
    private var reference: CGImage?

    private static func protectedProcesses() -> Set<pid_t> {
        Set(
            NSWorkspace.shared.runningApplications.compactMap { app in
                AppTarget.protected(name: app.localizedName, bundleID: app.bundleIdentifier)
                    ? app.processIdentifier : nil
            })
    }

    func stop() {
        generation &+= 1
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

    /// A fresh still using the exact stream filter catches a changed target
    /// even if the stream went idle during a model call or user review.
    func verify(_ points: [Point], on screen: DisplaySpace) async throws {
        try Task.checkCancellation()
        guard screen == display, let reference, let capture, let source, source.available,
            CGPreflightScreenCaptureAccess(), excluded == Self.protectedProcesses()
        else { throw DesktopError.changed }
        let fresh = try await SCScreenshotManager.captureImage(
            contentFilter: capture.filter,
            configuration: capture.config)
        try Task.checkCancellation()
        guard source === self.source, source.available, reference === self.reference,
            excluded == Self.protectedProcesses()
        else { throw DesktopError.changed }
        try TargetCheck.verify(points, original: reference, current: fresh)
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
        config.width = Int(screen.captureSize.width)
        config.height = Int(screen.captureSize.height)
        config.minimumFrameInterval = CMTime(value: 1, timescale: 12)
        config.queueDepth = 4
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.showsCursor = false
        config.colorSpaceName = CGColorSpace.sRGB
        config.capturesAudio = false
        config.streamName = "Bellyflop"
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

    package static func recognize(_ image: CGImage) async throws -> String {
        if let text = try await read(image, level: .fast, timeout: .milliseconds(1200)), !text.isEmpty {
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
        // Prefer CPU for the fallback so the local planner can use the GPU.
        if level == .accurate, let devices = try? request.supportedComputeStageDevices[.main] {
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
    private var stopped = false
    private let context = CIContext(options: [.cacheIntermediates: false])

    var available: Bool { lock.withLock { !stopped && latest != nil } }

    func invalidate() {
        lock.withLock {
            latest = nil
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
        accept(status, image: sample.imageBuffer)
    }

    func accept(_ status: SCFrameStatus, image: CVPixelBuffer?) {
        switch status {
        case .complete:
            lock.withLock { if !stopped { latest = image } }
        case .idle, .started: break
        case .stopped, .suspended, .blank: invalidate()
        @unknown default: invalidate()
        }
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
                if jpeg {
                    guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                        let data = context.jpegRepresentation(
                            of: image, colorSpace: space,
                            options: [
                                CIImageRepresentationOption(
                                    rawValue: kCGImageDestinationLossyCompressionQuality as String): 0.8
                            ])
                    else { throw DesktopError.noFrame }
                    frame.jpeg = data
                }
                if ocr { frame.text = try await Frame.recognize(cg) }
                guard !lock.withLock({ stopped }) else { throw DesktopError.noFrame }
                return frame
            }
            try await Task.sleep(for: .milliseconds(16))
        }
        throw DesktopError.noFrame
    }
}
