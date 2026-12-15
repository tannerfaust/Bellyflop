import CryptoKit
import Darwin
import Flight
import Foundation

/// The download hashes pin both GGUF files and the distribution archive. A separate
/// runtime fingerprint also checks an existing extraction before we execute any code.
struct LiveAssets: Sendable {
    static let release = "b13327"
    static let revision = "2a8538c2e2d4687953a86c422c7c623cfd022880"
    static let root = URL.applicationSupportDirectory.appending(path: "Bellyflop/Live")
    static let current = LiveAssets(home: root)
    static var supported: Bool {
        #if arch(arm64)
            true
        #else
            false
        #endif
    }

    struct File: Sendable {
        let name: String
        let size: Int64
        let sha256: String
        let label: String

        var url: URL {
            if name.hasSuffix(".tgz") {
                return URL(
                    string:
                        "https://github.com/ggml-org/llama.cpp/releases/download/\(release)/llama-\(release)-bin-macos-arm64.tar.gz"
                )!
            }
            return URL(
                string: "https://huggingface.co/ggml-org/gemma-4-E2B-it-GGUF/resolve/\(revision)/\(name)")!
        }

        func verify(at file: URL) throws {
            let initial = try Stamp(file, kind: S_IFREG)
            guard initial.size == size, try Self.digest(file, initial: initial) == sha256 else {
                throw FlightError.message("\(label) failed verification. Use Verify in Live settings.")
            }
        }

        fileprivate static func digest(_ file: URL, initial: Stamp) throws -> String {
            try Task.checkCancellation()
            let descriptor = open(file.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
            guard descriptor >= 0 else { throw invalid }
            let input = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
            defer { try? input.close() }
            var opened = stat()
            guard fstat(descriptor, &opened) == 0, try Stamp(opened, kind: S_IFREG) == initial else {
                throw invalid
            }
            var hash = SHA256()
            var count: Int64 = 0
            while let bytes = try input.read(upToCount: 4 * 1024 * 1024), !bytes.isEmpty {
                try Task.checkCancellation()
                count += Int64(bytes.count)
                guard count <= initial.size else { throw invalid }
                hash.update(data: bytes)
            }
            guard count == initial.size, try Stamp(file, kind: S_IFREG) == initial else { throw invalid }
            return hex(hash.finalize())
        }
    }

    /// Process-local cache only. An on-disk receipt from an earlier run never authorizes code.
    fileprivate struct Stamp: Equatable, Sendable {
        let device: dev_t
        let inode: ino_t
        let size: Int64
        let modified, changed: timespec

        init(_ url: URL, kind: mode_t) throws {
            var attributes = stat()
            guard lstat(url.path, &attributes) == 0 else { throw invalid }
            try self.init(attributes, kind: kind)
        }

        init(_ attributes: stat, kind: mode_t) throws {
            guard attributes.st_mode & S_IFMT == kind else { throw invalid }
            device = attributes.st_dev
            inode = attributes.st_ino
            size = attributes.st_size
            modified = attributes.st_mtimespec
            changed = attributes.st_ctimespec
        }

        static func == (a: Stamp, b: Stamp) -> Bool {
            a.device == b.device && a.inode == b.inode && a.size == b.size
                && a.modified.tv_sec == b.modified.tv_sec && a.modified.tv_nsec == b.modified.tv_nsec
                && a.changed.tv_sec == b.changed.tv_sec && a.changed.tv_nsec == b.changed.tv_nsec
        }
    }

    private actor ModelChecks {
        var stamps = [String: Stamp]()
        @discardableResult func check(_ file: File, at url: URL, force: Bool) throws -> Stamp {
            try Task.checkCancellation()
            let stamp = try Stamp(url, kind: S_IFREG)
            if !force, stamps[file.sha256] == stamp { return stamp }
            try file.verify(at: url)
            guard try Stamp(url, kind: S_IFREG) == stamp else { throw invalid }
            stamps[file.sha256] = stamp
            return stamp
        }
    }
    private static let checks = ModelChecks()
    private static let invalid = FlightError.message(
        "Local Live files changed or are missing. Open Live settings to verify or install them.")

    struct Manifest: Sendable {
        let archive, encoder, weights: File
        let runtimeHash: String
        let runtimeEntries: Int
        var files: [File] { [archive, encoder, weights] }
        static let production = Manifest(
            archive: File(
                name: "runtime.tgz", size: 17_596_337,
                sha256: "362037b54d1471682ce5fc1c5fdeaaa63862ea0036c444ee2fdaf38370260a18", label: "llama.cpp"),
            encoder: File(
                name: "mmproj-gemma-4-E2B-it-Q8_0.gguf", size: 557_368_096,
                sha256: "042cc2561806cd3b5cb5efb25cab76911e3100c43cc09d854904f921924b1429",
                label: "Audio and vision encoder"),
            weights: File(
                name: "gemma-4-E2B-it-Q4_0.gguf", size: 2_841_481_184,
                sha256: "8e30dff3ac4c8434c49a7036fa15564bdbb6044e42bf04550bf1a096ad7e6a52", label: "Gemma 4 E2B"
            ),
            runtimeHash: "72392467e0afe9edb0dd0be104da6039c571b6c41eab1c2353cd881587ece6d5",
            runtimeEntries: 61)
    }

    let home: URL
    let manifest: Manifest
    init(home: URL, manifest: Manifest = .production) {
        self.home = home
        self.manifest = manifest
    }

    static var runtimeName: String { "llama-\(release)" }
    var directory: URL { home.appending(path: "gemma4-e2b-\(Self.release)") }
    var executable: URL { directory.appending(path: "\(Self.runtimeName)/llama-server") }

    /// Fast UI availability check. Only verifyForLaunch() permits execution.
    var installed: Bool {
        let fm = FileManager.default
        guard Self.supported, (try? Stamp(directory, kind: S_IFDIR)) != nil,
            (try? Stamp(executable, kind: S_IFREG)) != nil, fm.isExecutableFile(atPath: executable.path),
            (try? Self.runtimeNames(directory.appending(path: Self.runtimeName)))?.count
                == manifest.runtimeEntries
        else { return false }
        return [manifest.encoder, manifest.weights].allSatisfy { item in
            let file = directory.appending(path: item.name)
            return (try? Stamp(file, kind: S_IFREG))?.size == item.size && fm.isReadableFile(atPath: file.path)
        }
    }

    private static func runtimeNames(_ folder: URL) throws -> [String] {
        _ = try Stamp(folder, kind: S_IFDIR)
        return try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0 != ".DS_Store" }
            .sorted()
    }

    private static func hex(_ digest: SHA256Digest) -> String {
        digest.map { String(format: "%02x", $0) }.joined()
    }

    /// Regenerate for a new pinned release from its extracted, flat runtime directory.
    /// Hash sorted UTF-8 lines of file name, length and SHA-256, or exact symlink target.
    static func runtimeHash(at folder: URL) throws -> String {
        let fm = FileManager.default
        let names = try runtimeNames(folder)
        guard names.count <= 128, fm.isExecutableFile(atPath: folder.appending(path: "llama-server").path)
        else { throw invalid }
        var inventory = SHA256()
        var size: Int64 = 0
        for name in names {
            try Task.checkCancellation()
            guard name.rangeOfCharacter(from: .controlCharacters) == nil else { throw invalid }
            let file = folder.appending(path: name)
            let record: String
            if (try? Stamp(file, kind: S_IFLNK)) != nil {
                let target = try fm.destinationOfSymbolicLink(atPath: file.path)
                guard names.contains(target) else { throw invalid }
                record = "L\t\(name)\t\(target)\n"
            } else {
                let stamp = try Stamp(file, kind: S_IFREG)
                guard stamp.size <= 64 * 1024 * 1024 - size else { throw invalid }
                size += stamp.size
                record = "F\t\(name)\t\(stamp.size)\t\(try File.digest(file, initial: stamp))\n"
            }
            inventory.update(data: Data(record.utf8))
        }
        return hex(inventory.finalize())
    }

    private func verifyRuntime(in folder: URL) throws {
        guard try Self.runtimeHash(at: folder.appending(path: Self.runtimeName)) == manifest.runtimeHash
        else { throw Self.invalid }
    }

    func verifyForLaunch() async throws {
        try Task.checkCancellation()
        guard installed else { throw Self.invalid }
        var checked = [(URL, Stamp)]()
        for file in [manifest.encoder, manifest.weights] {
            let url = directory.appending(path: file.name)
            checked.append((url, try await Self.checks.check(file, at: url, force: false)))
        }
        // Recheck the executable, every library and symlink immediately before launching.
        try verifyRuntime(in: directory)
        for (url, stamp) in checked {
            guard try Stamp(url, kind: S_IFREG) == stamp else { throw Self.invalid }
        }
        try Task.checkCancellation()
    }

    typealias Update = @Sendable (String, Double) -> Void
    typealias Fetch = @Sendable (File, @escaping @Sendable (Int64) -> Void) async throws -> URL

    func install(repair: Bool = false, update: @escaping Update) async throws {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForResource = 7200
        config.urlCredentialStorage = nil
        config.httpCookieStorage = nil
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        try await install(
            repair: repair,
            fetch: { file, report in
                let delegate = Download(size: file.size, report: report)
                let (tmp, response) = try await session.download(from: file.url, delegate: delegate)
                guard (response as? HTTPURLResponse)?.statusCode == 200, response.url?.scheme == "https" else {
                    try? FileManager.default.removeItem(at: tmp)
                    throw FlightError.message("Couldn’t download \(file.label). Check your connection.")
                }
                return tmp
            }, update: update)
    }

    func install(repair: Bool, fetch: Fetch, update: @escaping Update) async throws {
        guard Self.supported else { throw FlightError.message("Local Live needs an Apple silicon Mac.") }
        let fm = FileManager.default
        var good = Set<String>()
        if (try? Stamp(directory, kind: S_IFDIR)) != nil {
            for file in manifest.files {
                try Task.checkCancellation()
                update("Checking \(file.label)…", 0)
                do {
                    if file.name == manifest.archive.name {
                        try verifyRuntime(in: directory)
                    } else {
                        try await Self.checks.check(
                            file, at: directory.appending(path: file.name), force: repair)
                    }
                    good.insert(file.name)
                } catch { try Task.checkCancellation() }
            }
        }
        try Task.checkCancellation()
        if good.count == manifest.files.count {
            update("Verified", 1)
            return
        }

        let stage = home.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try fm.createDirectory(
            at: stage, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: stage) }
        let needed = manifest.files.filter { !good.contains($0.name) }.reduce(Int64(0)) { $0 + $1.size }
        if let free = try? stage.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            .volumeAvailableCapacityForImportantUsage,
            free < needed + 100_000_000
        {
            throw FlightError.message("Free up more space to install Live.")
        }

        var offset: Int64 = 0
        for file in manifest.files {
            try Task.checkCancellation()
            let runtime = file.name == manifest.archive.name
            let name = runtime ? Self.runtimeName : file.name
            let destination = stage.appending(path: name)
            if good.contains(file.name) {
                // APFS clones avoid a second multi-gigabyte allocation during repair.
                try fm.copyItem(at: directory.appending(path: name), to: destination)
            } else {
                let previous = offset
                update(file.label, Double(previous) / Double(needed))
                let tmp = try await fetch(file) { bytes in
                    update(file.label, Double(previous + bytes) / Double(needed))
                }
                defer { try? fm.removeItem(at: tmp) }
                try Task.checkCancellation()
                offset += file.size
                update("Checking \(file.label)…", Double(offset) / Double(needed))
                if runtime {
                    try file.verify(at: tmp)
                    try await Self.unpack(tmp, to: stage)
                } else {
                    try fm.moveItem(at: tmp, to: destination)
                }
            }
            if runtime {
                try verifyRuntime(in: stage)
            } else {
                try await Self.checks.check(file, at: destination, force: true)
            }
        }
        try Task.checkCancellation()
        if fm.fileExists(atPath: directory.path) {
            _ = try fm.replaceItemAt(directory, withItemAt: stage)
        } else {
            try fm.moveItem(at: stage, to: directory)
        }
        update("Verified", 1)
    }

    static func unpack(_ archive: URL, to stage: URL) async throws {
        let tar = Process()
        tar.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        tar.arguments = ["-xzf", archive.path, "-C", stage.path]
        tar.environment = ["PATH": "/usr/bin:/bin"]
        tar.standardError = FileHandle.nullDevice
        let status = try await LiveProcess.run(tar, timeout: .seconds(30))
        guard status.code == 0 else { throw FlightError.message("Couldn’t unpack the local Live engine.") }
    }
}

private final class Download: NSObject, URLSessionDownloadDelegate {
    let size: Int64
    let report: @Sendable (Int64) -> Void
    init(size: Int64, report: @escaping @Sendable (Int64) -> Void) {
        self.size = size
        self.report = report
    }

    func urlSession(
        _ session: URLSession, task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(request.url?.scheme == "https" ? request : nil)
    }

    func urlSession(
        _ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL
    ) {}
    func urlSession(
        _ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64
    ) {
        guard totalBytesWritten <= size else {
            downloadTask.cancel()
            return
        }
        if totalBytesWritten / 4_000_000 != (totalBytesWritten - bytesWritten) / 4_000_000 {
            report(totalBytesWritten)
        }
    }
}
