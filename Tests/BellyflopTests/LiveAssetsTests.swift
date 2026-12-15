import CryptoKit
import Darwin
import Flight
import Foundation
import Testing
import os

@testable import Bellyflop

@Suite(.timeLimit(.minutes(1)))
struct LiveAssetsTests {
    private static let archivePath = ProcessInfo.processInfo.environment["BELLYFLOP_RUNTIME_FIXTURE"]

    // All mutable files live in disposable folders. The real installation is never consulted.
    private static func temporaryFolder() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appending(path: String(UUID().uuidString.prefix(16)))
        try FileManager.default.createDirectory(
            at: root, withIntermediateDirectories: false,
            attributes: [.posixPermissions: 0o700])
        return root
    }

    private struct Fixture: Sendable {
        let folder: URL
        let assets: LiveAssets
        let downloads = OSAllocatedUnfairLock(initialState: [String]())

        init(_ folder: URL, script: String = "#!/bin/sh\nexit 0\n") async throws {
            self.folder = folder
            let fm = FileManager.default
            let runtime = folder.appending(path: LiveAssets.runtimeName)
            try fm.createDirectory(at: runtime, withIntermediateDirectories: false)
            let server = runtime.appending(path: "llama-server")
            try Data(script.utf8).write(to: server)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: server.path)
            try Data("library".utf8).write(to: runtime.appending(path: "library.1"))
            try fm.createSymbolicLink(
                atPath: runtime.appending(path: "library").path, withDestinationPath: "library.1")
            let tar = Process()
            tar.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
            tar.environment = ["COPYFILE_DISABLE": "1", "PATH": "/usr/bin:/bin"]
            tar.currentDirectoryURL = folder
            tar.arguments = ["-czf", "runtime.tgz", LiveAssets.runtimeName]
            let result = try await LiveProcess.run(tar, timeout: .seconds(5))
            try #require(result.code == 0)
            func record(_ name: String, data: Data) throws -> LiveAssets.File {
                try data.write(to: folder.appending(path: name))
                let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
                return .init(name: name, size: Int64(data.count), sha256: digest, label: name)
            }
            let archive = try Data(contentsOf: folder.appending(path: "runtime.tgz"))
            let manifest = try LiveAssets.Manifest(
                archive: record("runtime.tgz", data: archive),
                encoder: record("encoder", data: Data("audio".utf8)),
                weights: record("weights", data: Data("model".utf8)),
                runtimeHash: LiveAssets.runtimeHash(at: runtime), runtimeEntries: 3)
            assets = LiveAssets(home: folder.appending(path: "home"), manifest: manifest)
        }

        func install(repair: Bool = false) async throws {
            downloads.withLock { $0 = [] }
            try await assets.install(
                repair: repair,
                fetch: { file, update in
                    downloads.withLock { $0.append(file.name) }
                    let temporary = folder.appending(path: UUID().uuidString)
                    try FileManager.default.copyItem(at: folder.appending(path: file.name), to: temporary)
                    update(file.size)
                    return temporary
                }, update: { _, _ in })
        }
    }

    @Test(.enabled(if: archivePath != nil))
    func pinnedRuntimeMatchesDistribution() async throws {
        let archive = URL(fileURLWithPath: try #require(Self.archivePath))
        let folder = try Self.temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let manifest = LiveAssets.Manifest.production
        try manifest.archive.verify(at: archive)
        try await LiveAssets.unpack(archive, to: folder)
        let runtime = folder.appending(path: LiveAssets.runtimeName)
        #expect(try LiveAssets.runtimeHash(at: runtime) == manifest.runtimeHash)
        #expect(
            try FileManager.default.contentsOfDirectory(atPath: runtime.path).count == manifest.runtimeEntries)
    }

    @Test(.enabled(if: LiveAssets.supported))
    func verifiesAndRepairsOnlyChangedAssets() async throws {
        let folder = try Self.temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = try await Fixture(folder)
        let assets = source.assets
        try await source.install()
        #expect(assets.installed)
        #expect(source.downloads.withLock { $0 } == ["runtime.tgz", "encoder", "weights"])
        try await assets.verifyForLaunch()
        try await source.install(repair: true)
        #expect(source.downloads.withLock { $0.isEmpty })

        // Force a same-length edit and reset mtime. The prior verification must be invalidated.
        let weights = assets.directory.appending(path: "weights")
        let date = try FileManager.default.attributesOfItem(atPath: weights.path)[.modificationDate]
        try Data("other".utf8).write(to: weights)
        try FileManager.default.setAttributes(
            [.modificationDate: try #require(date)], ofItemAtPath: weights.path)
        await #expect(throws: FlightError.self) { try await assets.verifyForLaunch() }
        try await source.install(repair: true)
        #expect(source.downloads.withLock { $0 } == ["weights"])
        try await assets.verifyForLaunch()

        let link = assets.executable.deletingLastPathComponent().appending(path: "library")
        try FileManager.default.removeItem(at: link)
        try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: "llama-server")
        await #expect(throws: FlightError.self) { try await assets.verifyForLaunch() }
        try await source.install(repair: true)
        #expect(source.downloads.withLock { $0 } == ["runtime.tgz"])
        try await assets.verifyForLaunch()

        try Data("#!/bin/sh\nexit 1\n".utf8).write(to: assets.executable)
        await #expect(throws: FlightError.self) { try await assets.verifyForLaunch() }
        try await source.install()
        #expect(source.downloads.withLock { $0 } == ["runtime.tgz"])
        try await assets.verifyForLaunch()
    }

    @Test(.enabled(if: LiveAssets.supported))
    func failedRepairPreservesWorkingFilesAndCleansStaging() async throws {
        let folder = try Self.temporaryFolder()
        let fm = FileManager.default
        defer { try? fm.removeItem(at: folder) }
        let source = try await Fixture(folder)
        let assets = source.assets
        try await source.install()
        let encoder = assets.directory.appending(path: "encoder")
        try fm.removeItem(at: encoder)
        try fm.createSymbolicLink(at: encoder, withDestinationURL: folder.appending(path: "encoder"))
        #expect(!assets.installed)
        await #expect(throws: FlightError.self) { try await assets.verifyForLaunch() }
        try Data("wrong".utf8).write(to: folder.appending(path: "encoder"))
        await #expect(throws: FlightError.self) { try await source.install(repair: true) }
        #expect(try Data(contentsOf: assets.directory.appending(path: "weights")) == Data("model".utf8))
        #expect(try fm.contentsOfDirectory(atPath: assets.home.path) == [assets.directory.lastPathComponent])
        let pending = Task {
            try await assets.install(
                repair: true,
                fetch: { _, _ in
                    try await Task.sleep(for: .seconds(20))
                    throw CancellationError()
                }, update: { _, _ in })
        }
        try await Task.sleep(for: .milliseconds(80))
        pending.cancel()
        await #expect(throws: CancellationError.self) { try await pending.value }
        #expect(try fm.contentsOfDirectory(atPath: assets.home.path) == [assets.directory.lastPathComponent])
    }

    @Test func boundedProcessWaitAndCancellation() async throws {
        func sleeper() -> Process {
            let child = Process()
            child.executableURL = URL(fileURLWithPath: "/bin/sleep")
            child.arguments = ["8"]
            return child
        }
        let child = sleeper()
        let result = try await LiveProcess.run(child, timeout: .milliseconds(100))
        #expect(result.code != 0 && !child.isRunning)
        let cancelled = sleeper()
        let task = Task { try await LiveProcess.run(cancelled, timeout: .seconds(10)) }
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        while !cancelled.isRunning && .now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        try #require(cancelled.isRunning)
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        while cancelled.isRunning && .now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        #expect(!cancelled.isRunning)
    }

    @MainActor @Test(.enabled(if: LiveAssets.supported))
    func stoppingDuringStartupRemovesPrivateSessionFolder() async throws {
        let folder = try Self.temporaryFolder()
        let fm = FileManager.default
        defer { try? fm.removeItem(at: folder) }
        // Exercise escalation for a mock engine that never creates a socket and ignores SIGTERM.
        let script = "#!/bin/sh\ntrap '' TERM\npwd > \"$0.cwd\"\nexec /bin/sleep 8\n"
        let source = try await Fixture(folder, script: script)
        try await source.install()
        let model = LocalLive(assets: source.assets)
        let start = Task { try await model.start() }
        defer {
            start.cancel()
            model.stop()
        }
        let marker = source.assets.executable.appendingPathExtension("cwd")
        let ready = ContinuousClock.now.advanced(by: .seconds(3))
        while !fm.fileExists(atPath: marker.path) && .now < ready {
            try await Task.sleep(for: .milliseconds(20))
        }
        let work = try String(contentsOf: marker, encoding: .utf8).trimmingCharacters(
            in: .whitespacesAndNewlines)
        try #require(!work.isEmpty && fm.fileExists(atPath: work))
        model.stop()
        do {
            try await start.value
            Issue.record("A stopped model became ready.")
        } catch { #expect(error is CancellationError) }
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while fm.fileExists(atPath: work) && .now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        #expect(!fm.fileExists(atPath: work))
    }
}

extension LiveAssetsTests {
    /// Talk to the system curl over a real Unix socket. No IP listener, microphone or installed model.
    @Test func privateSocketExchangeAndCancellation() async throws {
        let folder = try Self.temporaryFolder()
        let fm = FileManager.default
        defer { try? fm.removeItem(at: folder) }
        let path = folder.appending(path: "live.sock")
        try Data().write(to: path)
        #expect(!LiveSocket.available(in: folder))
        try fm.removeItem(at: path)
        let listener = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        try #require(listener >= 0)
        defer { Darwin.close(listener) }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        let bytes = path.path.utf8CString
        try #require(bytes.count <= MemoryLayout.size(ofValue: address.sun_path))
        withUnsafeMutableBytes(of: &address.sun_path) { buffer in
            buffer.copyBytes(from: bytes.map { UInt8(bitPattern: $0) })
        }
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(listener, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        try #require(bound == 0)
        try #require(Darwin.listen(listener, 2) == 0)
        try #require(LiveSocket.available(in: folder))
        let answer = #"{"status":"ok"}"#
        let reply = Task.detached {
            var status = pollfd(fd: listener, events: Int16(POLLIN), revents: 0)
            guard poll(&status, 1, 3000) == 1 else { return false }
            let connection = Darwin.accept(listener, nil, nil)
            guard connection >= 0 else { return false }
            defer { Darwin.close(connection) }
            status.fd = connection
            guard poll(&status, 1, 3000) == 1 else { return false }
            var request = [UInt8](repeating: 0, count: 4096)
            let size = Darwin.read(connection, &request, request.count)
            guard size > 0, String(decoding: request.prefix(size), as: UTF8.self).hasPrefix("GET /health ")
            else {
                return false
            }
            let message =
                "HTTP/1.1 200 OK\r\nConnection: close\r\nContent-Length: \(answer.utf8.count)\r\n\r\n\(answer)"
            var flag: Int32 = 1
            guard
                setsockopt(connection, SOL_SOCKET, SO_NOSIGPIPE, &flag, socklen_t(MemoryLayout<Int32>.size))
                    == 0
            else { return false }
            return message.withCString {
                Darwin.write(connection, $0, message.utf8.count) == message.utf8.count
            }
        }
        let result = try await LiveSocket.request(at: folder, body: nil)
        #expect(result == Data(answer.utf8))
        #expect(await reply.value)

        // A pending connection with no server response would normally wait 45 seconds.
        let pending = Task { try await LiveSocket.request(at: folder, body: Data(count: 1024 * 1024)) }
        let waiting = await Task.detached {
            var status = pollfd(fd: listener, events: Int16(POLLIN), revents: 0)
            return poll(&status, 1, 3000)
        }.value
        pending.cancel()
        try #require(waiting == 1)
        let began = ContinuousClock.now
        await #expect(throws: CancellationError.self) { try await pending.value }
        #expect(began.duration(to: .now) < .seconds(2))
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
        #expect(!LiveSocket.available(in: folder))
    }
}
