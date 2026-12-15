import CryptoKit
import Flight
import Foundation
import Providers

/// An opt-in, isolated Ollama installation. Does not reconfigure a user's own server.
@MainActor
final class Runtime {
    static let base = "http://127.0.0.1:21438"
    static let version = "0.40.22"
    static let directory = URL.applicationSupportDirectory.appending(
        path: "Bellyflop", directoryHint: .isDirectory)
    static let bin = directory.appending(path: "ollama-\(version)")
    static let executable = bin.appending(path: "ollama")
    static var installed: Bool { FileManager.default.isExecutableFile(atPath: executable.path) }
    private var server: Process?
    private var starting: Task<Void, Error>?

    func install() async throws {
        guard !Self.installed else { return }
        try await Self.installArchive(in: Self.directory)
    }

    static func installArchive(in home: URL) async throws {
        let destination = home.appending(path: Self.bin.lastPathComponent)
        let url = URL(
            string: "https://github.com/ollama/ollama/releases/download/v\(Self.version)/ollama-darwin.tgz")!
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let (archive, response) = try await session.download(from: url)
        defer { try? FileManager.default.removeItem(at: archive) }
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw FlightError.message("Runtime download failed. Check your connection.")
        }
        try Task.checkCancellation()
        try await Task.detached(priority: .userInitiated) {
            let hash = SHA256.hash(data: try Data(contentsOf: archive, options: .mappedIfSafe))
            guard
                hash.map({ String(format: "%02x", $0) }).joined()
                    == "52d17a0e4611b998c30aab437361a93503e0a9d0c9dc89e8f7eec21794aaa042"
            else {
                throw FlightError.message("The Ollama archive failed verification. Nothing was installed.")
            }
            let fm = FileManager.default
            let stage = home.appending(path: UUID().uuidString)
            try fm.createDirectory(
                at: stage, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            defer { try? fm.removeItem(at: stage) }
            let tar = Process()
            tar.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
            tar.arguments = ["-xzf", archive.path, "-C", stage.path]
            try tar.run()
            tar.waitUntilExit()
            guard tar.terminationStatus == 0, fm.isExecutableFile(atPath: stage.appending(path: "ollama").path)
            else {
                throw FlightError.message("Couldn’t extract Ollama. Check available disk space.")
            }
            try fm.moveItem(at: stage, to: destination)
        }.value
    }

    /// Scope offline operation and MLX cache policy to the managed child.
    static func serverEnvironment(home: URL, models: URL) -> [String: String] {
        [
            "HOME": home.path, "OLLAMA_MODELS": models.path,
            "OLLAMA_HOST": "127.0.0.1:21438", "OLLAMA_NO_CLOUD": "1",
            "OLLAMA_KV_CACHE_DISK_SIZE": "0",
            "OLLAMA_CONTEXT_LENGTH": "8192", "OLLAMA_KEEP_ALIVE": "2m",
            "PATH": "/usr/bin:/bin", "TMPDIR": NSTemporaryDirectory(),
        ]
    }

    func start() async throws {
        if let starting { return try await starting.value }
        if server?.isRunning == true { return }
        guard Self.installed else {
            throw FlightError.message(
                "Open Models to install a local model or connect a provider. Type “help” for built-in commands."
            )
        }
        let task = Task {
            let home = Self.directory.appending(path: "home")
            let models = Self.directory.appending(path: "models")
            for path in [home, models] {
                try FileManager.default.createDirectory(
                    at: path, withIntermediateDirectories: true,
                    attributes: [.posixPermissions: 0o700])
            }
            let process = Process()
            process.executableURL = Self.executable
            process.currentDirectoryURL = Self.bin
            process.arguments = ["serve"]
            process.environment = Self.serverEnvironment(home: home, models: models)
            process.standardError = FileHandle.nullDevice
            process.standardOutput = FileHandle.nullDevice
            try process.run()
            self.server = process
            let client = try ModelClient(kind: .ollama, baseURL: Self.base)
            for _ in 0..<50 {
                try await Task.sleep(for: .milliseconds(160))
                guard process.isRunning else { break }
                if (try? await client.models()) != nil {
                    try await Task.sleep(for: .milliseconds(100))
                    if process.isRunning { return }
                }
            }
            self.stopServer()
            throw FlightError.message(
                "Ollama couldn’t start. Check that port 21438 is free or use an existing server.")
        }
        starting = task
        defer { starting = nil }
        try await task.value
    }

    private func stopServer() {
        if let server, server.isRunning { server.terminate() }
        server = nil
    }
    func stop() {
        starting?.cancel()
        stopServer()
    }
}
