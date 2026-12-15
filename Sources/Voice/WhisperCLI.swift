import Darwin
import Foundation
import Security

/// Runs whisper.cpp locally for an utterance or a partial transcript. No audio files or shell.
struct WhisperCLI: Sendable {
    let executable: URL
    let model: URL
    let language: String
    private let bundled: URL?

    init(
        executable: URL, model: URL, language: String,
        bundled: URL? = Bundle.main.url(forAuxiliaryExecutable: "whisper-cli")
    ) {
        self.executable = executable
        self.model = model
        self.language = language.lowercased()
        self.bundled = bundled
    }

    func validate() throws {
        guard executable.isFileURL, model.isFileURL, executable.host?.isEmpty != false,
            model.host?.isEmpty != false, !model.path.contains("\0")
        else {
            throw VoiceError("Choose a local Whisper model and executable.")
        }
        let path = executable.standardizedFileURL.path
        let resolved = executable.resolvingSymlinksInPath()
        let homebrew = ["/opt/homebrew", "/usr/local"].contains { prefix in
            path == prefix + "/bin/whisper-cli"
                && (path == resolved.path || resolved.path.hasPrefix(prefix + "/Cellar/whisper-cpp/")
                    || resolved.path.hasPrefix(prefix + "/Cellar/whisper.cpp/"))
        }
        let embedded = bundled?.standardizedFileURL.path == path && resolved.path == path
        guard homebrew || embedded, resolved.lastPathComponent == "whisper-cli",
            FileManager.default.isExecutableFile(atPath: resolved.path),
            try resolved.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true
        else {
            throw VoiceError("Use the bundled whisper-cli or install whisper.cpp with Homebrew.")
        }
        if embedded {
            var code: SecStaticCode?
            let flags = SecCSFlags()
            guard SecStaticCodeCreateWithPath(resolved as CFURL, flags, &code) == errSecSuccess,
                let code, SecStaticCodeCheckValidity(code, flags, nil) == errSecSuccess
            else {
                throw VoiceError("The bundled whisper-cli signature is invalid. Reinstall the app.")
            }
        }
        guard
            language == "auto"
                || ((2...3).contains(language.utf8.count)
                    && language.utf8.allSatisfy({ (97...122).contains($0) }))
        else {
            throw VoiceError("Choose automatic detection or a Whisper language code such as en.")
        }
        guard (try? model.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
            let file = try? FileHandle(forReadingFrom: model)
        else {
            throw VoiceError("Choose a readable whisper.cpp model on this Mac.")
        }
        defer { try? file.close() }
        // GGML's 0x67676d6c magic is little-endian on disk.
        guard try file.read(upToCount: 4) == Data("lmgg".utf8) else {
            throw VoiceError("Choose a GGML model built for whisper.cpp.")
        }
    }

    var arguments: [String] {
        // The CLI suppresses the default print callback for a "-" output basename.
        // Override the basename without requesting any output files.
        ["-m", model.path, "-l", language, "-nt", "-np", "-sns", "-of", "/dev/null", "-f", "-"]
    }

    func transcribe(_ wav: Data) async throws -> String? {
        try Task.checkCancellation()
        try validate()
        let process = Process()
        let input = Pipe()
        let output = Pipe()
        let exited = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in exited.signal() }
        process.executableURL = executable.resolvingSymlinksInPath()
        process.arguments = arguments
        process.environment = ProcessInfo.processInfo.environment.filter {
            ["HOME", "TMPDIR", "LANG"].contains($0.key)
        }
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        // Cancelling a child during a write must never send SIGPIPE to the app.
        guard fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1) != -1 else {
            throw VoiceError("Couldn’t prepare Whisper audio input.")
        }
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            try process.run()
            if Task.isCancelled && process.isRunning { process.terminate() }
            let timeout = DispatchWorkItem { [weak process] in
                if let process, process.isRunning { process.terminate() }
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + 60, execute: timeout)
            defer { timeout.cancel() }
            let result: Result<Data, Error> = await withCheckedContinuation { continuation in
                // The CLI consumes stdin to EOF before producing its first segment.
                DispatchQueue.global(qos: .userInitiated).async {
                    do {
                        try input.fileHandleForWriting.write(contentsOf: wav)
                        try input.fileHandleForWriting.close()
                        var bytes = Data()
                        while let chunk = try output.fileHandleForReading.read(upToCount: 4096), !chunk.isEmpty
                        {
                            bytes.append(chunk)
                            guard bytes.count <= 32_768 else { throw VoiceError("Unexpected Whisper output.") }
                        }
                        // Do not spin a worker's run loop or wait indefinitely after EOF.
                        guard exited.wait(timeout: .now() + 3) == .success else {
                            throw VoiceError("Whisper didn’t finish closing its audio stream.")
                        }
                        guard process.terminationStatus == 0 else {
                            throw VoiceError("Whisper stopped. Check the model and language, then try again.")
                        }
                        continuation.resume(returning: .success(bytes))
                    } catch {
                        try? input.fileHandleForWriting.close()
                        if process.isRunning { process.terminate() }
                        continuation.resume(returning: .failure(error))
                    }
                }
            }
            try Task.checkCancellation()
            return Self.words(try result.get())
        } onCancel: {
            if process.isRunning { process.terminate() }
        }
    }

    static func words(_ bytes: Data) -> String? {
        guard let text = String(data: bytes, encoding: .utf8) else { return nil }
        let words = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { line in
                line.contains(where: { $0.isLetter || $0.isNumber })
                    && !(line.hasPrefix("[") && line.hasSuffix("]"))
                    && !(line.hasPrefix("(") && line.hasSuffix(")"))
            }.joined(separator: " ")
        return words.isEmpty ? nil : words
    }
}
