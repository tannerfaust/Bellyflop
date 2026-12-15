import CryptoKit
import Flight
import Foundation

enum SpeechEngine: String, Codable, CaseIterable {
    case apple = "Apple Speech"
    case whisper = "Whisper"
}

enum SpeechWeights {
    static var executable: URL? {
        let candidates = [
            Bundle.main.url(forAuxiliaryExecutable: "whisper-cli"),
            URL(fileURLWithPath: "/opt/homebrew/bin/whisper-cli"),
            URL(fileURLWithPath: "/usr/local/bin/whisper-cli"),
        ]
        return candidates.compactMap { $0 }.first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }
    static let folder = URL.applicationSupportDirectory.appending(path: "Bellyflop/Speech")
    static let base = folder.appending(path: "ggml-base.bin")
    static var installed: Bool { FileManager.default.isReadableFile(atPath: base.path) }

    static func install(in folder: URL = folder) async throws {
        let url = URL(string: "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-base.bin")!
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let (file, response) = try await session.download(from: url)
        defer { try? FileManager.default.removeItem(at: file) }
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw FlightError.message("Unable to download Whisper Base.")
        }
        try Task.checkCancellation()
        let digest = SHA256.hash(data: try Data(contentsOf: file, options: .mappedIfSafe))
        guard
            digest.map({ String(format: "%02x", $0) }).joined()
                == "60ed5bc3dd14eea856493d334349b405782ddcaf0028d4b5df4088345fba2efe"
        else {
            throw FlightError.message("Whisper Base failed verification. Nothing was installed.")
        }
        try Task.checkCancellation()
        let fm = FileManager.default
        try fm.createDirectory(
            at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try fm.moveItem(at: file, to: folder.appending(path: base.lastPathComponent))
    }
}
