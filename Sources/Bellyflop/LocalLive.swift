import AppKit
import Darwin
import Flight

/// One private Unix socket per local session. No media, API keys or user paths go in curl's arguments.
@MainActor final class LocalLive: NSObject {
    private var server: Process?
    private var directory: URL?
    private var generation = 0
    private let assets: LiveAssets

    init(assets: LiveAssets = .current) {
        self.assets = assets
        super.init()
        // A microphone check may be awaiting inference when the app quits. There may
        // be no more main-actor turns to run its asynchronous cancellation cleanup.
        NotificationCenter.default.addObserver(
            self, selector: #selector(quitting(_:)),
            name: NSApplication.willTerminateNotification, object: nil)
    }

    func start() async throws {
        try Task.checkCancellation()
        stop()
        let token = generation
        try await assets.verifyForLaunch()
        try Task.checkCancellation()
        guard generation == token else { throw CancellationError() }
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: false,
            attributes: [.posixPermissions: 0o700])
        let engine = Process()
        engine.executableURL = assets.executable
        engine.currentDirectoryURL = folder
        engine.arguments = [
            "--host", "live.sock", "--offline", "--no-ui", "--reasoning", "off",
            "-c", "4096", "-np", "1", "--image-max-tokens", "280", "--cache-ram", "0",
            "-m", assets.directory.appending(path: assets.manifest.weights.name).path,
            "--mmproj", assets.directory.appending(path: assets.manifest.encoder.name).path,
            "--alias", "local",
        ]
        engine.environment = ["HOME": folder.path, "TMPDIR": folder.path, "PATH": "/usr/bin:/bin"]
        engine.standardInput = FileHandle.nullDevice
        engine.standardError = FileHandle.nullDevice
        engine.standardOutput = FileHandle.nullDevice
        engine.terminationHandler = { _ in try? FileManager.default.removeItem(at: folder) }
        do { try engine.run() } catch {
            try? FileManager.default.removeItem(at: folder)
            throw FlightError.message("Couldn’t launch llama.cpp. Use Verify in Live settings.")
        }
        directory = folder
        server = engine
        do {
            let deadline = ContinuousClock.now.advanced(by: .seconds(60))
            while .now < deadline {
                try await Task.sleep(for: .milliseconds(220))
                guard server === engine, engine.isRunning else { break }
                if LiveSocket.available(in: folder),
                    let status = try? await LiveSocket.request(at: folder, body: nil),
                    let health = try? JSONSerialization.jsonObject(with: status) as? [String: Any],
                    health["status"] as? String == "ok", server === engine, engine.isRunning
                {
                    try Task.checkCancellation()
                    return
                }
            }
            try Task.checkCancellation()
            guard server === engine else { throw CancellationError() }
            throw FlightError.message(
                "Gemma couldn’t load. Close memory-heavy apps or use Verify in Live settings.")
        } catch {
            if server === engine { stop() }
            throw error
        }
    }

    func infer(_ window: LiveWindow, guide: Bool, instructions: String, history: [String]) async throws
        -> LiveResult
    {
        let result = try await predict(window, guide: guide, instructions: instructions, history: history)
        guard guide, let detail = result.detail(in: window) else { return result }
        let focused = try await predict(detail, guide: true, instructions: instructions, history: [])
        return LiveResult(heard: result.heard, action: focused.action, moment: result.moment)
    }

    private func predict(_ window: LiveWindow, guide: Bool, instructions: String, history: [String])
        async throws
        -> LiveResult
    {
        try Task.checkCancellation()
        guard let directory, let server, server.isRunning else {
            throw FlightError.message("Gemma isn’t running. Start Live again.")
        }
        let body = try LivePrompt.request(window, guide: guide, instructions: instructions, history: history)
        let bytes = try await LiveSocket.request(at: directory, body: body)
        try Task.checkCancellation()
        guard self.server === server, server.isRunning else { throw CancellationError() }
        return try LivePrompt.decode(bytes, window: window, guide: guide)
    }

    @objc private func quitting(_ notification: Notification) {
        if let server { LiveProcess.kill(server) }
        stop()
    }

    func stop() {
        generation &+= 1
        if let server { LiveProcess.stop(server) }
        directory = nil
        server = nil
    }

    deinit {
        if let server { LiveProcess.stop(server) }
    }
}

enum LiveProcess {
    static func kill(_ child: Process) {
        guard child.isRunning, child.processIdentifier > 0 else { return }
        Darwin.kill(child.processIdentifier, SIGKILL)
    }

    static func stop(_ child: Process) {
        guard child.isRunning, child.processIdentifier > 0 else { return }
        Darwin.kill(child.processIdentifier, SIGTERM)
        DispatchQueue.global().asyncAfter(deadline: .now() + 1) { kill(child) }
    }

    /// Apply an independent wall-clock deadline even if the child is blocked reading stdin.
    static func run(
        _ child: Process, timeout: Duration,
        transfer: @escaping @Sendable () async throws -> Data = { Data() }
    ) async throws -> (code: Int32, data: Data) {
        try Task.checkCancellation()
        let (terminated, status) = AsyncStream.makeStream(of: Int32.self)
        child.terminationHandler = { child in
            status.yield(child.terminationStatus)
            status.finish()
        }
        try child.run()
        let deadline = Task {
            try await Task.sleep(for: timeout)
            kill(child)
        }
        defer { deadline.cancel() }
        return try await withTaskCancellationHandler {
            do {
                let output = try await transfer()
                var iterator = terminated.makeAsyncIterator()
                guard let code = await iterator.next() else { throw CancellationError() }
                try Task.checkCancellation()
                return (code, output)
            } catch {
                kill(child)
                try Task.checkCancellation()
                throw error
            }
        } onCancel: {
            kill(child)
        }
    }
}

enum LiveSocket {
    static func available(in folder: URL) -> Bool {
        var entry = stat()
        guard lstat(folder.path, &entry) == 0, entry.st_mode & S_IFMT == S_IFDIR,
            entry.st_uid == geteuid(), entry.st_mode & 0o077 == 0,
            lstat(folder.appending(path: "live.sock").path, &entry) == 0,
            entry.st_mode & S_IFMT == S_IFSOCK, entry.st_uid == geteuid()
        else { return false }
        return true
    }

    /// Disable user configuration, redirects and proxies. Relative paths avoid sun_path limits.
    static func request(at folder: URL, body: Data?) async throws -> Data {
        try Task.checkCancellation()
        let failure = FlightError.message(
            "The local Live engine couldn’t process this input. Try a shorter request.")
        guard available(in: folder), body?.count ?? 0 <= 16 * 1024 * 1024 else { throw failure }
        let client = Process()
        client.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
        client.currentDirectoryURL = folder
        client.environment = ["PATH": "/usr/bin:/bin"]
        let timeout = body == nil ? 1 : 45
        let limit = 131_072
        var args = [
            "-q", "--fail", "--silent", "--noproxy", "*", "--proto", "=http",
            "--unix-socket", "live.sock", "--max-time", String(timeout), "--max-filesize", String(limit),
        ]
        if body != nil {
            args += ["--header", "Content-Type: application/json", "--data-binary", "@-"]
        }
        args.append(body == nil ? "http://localhost/health" : "http://localhost/v1/chat/completions")
        client.arguments = args
        let output = Pipe()
        let input = Pipe()
        client.standardInput = input
        client.standardOutput = output
        client.standardError = FileHandle.nullDevice
        let result = try await LiveProcess.run(client, timeout: .seconds(timeout + 1)) {
            try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    let writer = input.fileHandleForWriting
                    let reader = output.fileHandleForReading
                    defer {
                        try? writer.close()
                        try? reader.close()
                    }
                    do {
                        guard fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1) == 0 else { throw failure }
                        if let body { try writer.write(contentsOf: body) }
                        try writer.close()
                        var bytes = Data()
                        while let chunk = try reader.read(upToCount: limit + 1 - bytes.count), !chunk.isEmpty {
                            bytes.append(chunk)
                            guard bytes.count <= limit else { throw failure }
                        }
                        continuation.resume(returning: bytes)
                    } catch { continuation.resume(throwing: failure) }
                }
            }
        }
        guard result.code == 0, !result.data.isEmpty else { throw failure }
        return result.data
    }
}
