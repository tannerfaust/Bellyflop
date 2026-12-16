import Foundation

public enum ProviderKind: String, CaseIterable, Codable, Sendable {
    case ollama, openAI, anthropic

    public var defaultURL: String {
        switch self {
        case .ollama: "http://127.0.0.1:11434"
        case .openAI: "https://api.openai.com/v1"
        case .anthropic: "https://api.anthropic.com/v1"
        }
    }
}

/// The same validated address defines both the credential scope and the network destination.
struct Endpoint: Sendable {
    let kind: ProviderKind
    let base: URL
    let isLoopback: Bool

    init(kind: ProviderKind, baseURL: String) throws {
        let raw = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard raw.utf8.count <= 2048, raw.utf8.allSatisfy({ (33...126).contains($0) }),
            !raw.contains("%"), !raw.contains("\\"),
            var parts = URLComponents(string: raw, encodingInvalidCharacters: false),
            let scheme = parts.scheme?.lowercased(), let host = parts.host?.lowercased(), !host.isEmpty,
            parts.port.map({ (1...65535).contains($0) }) ?? true,
            parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
            !parts.path.contains("//"),
            !parts.path.split(separator: "/").contains(where: { $0 == "." || $0 == ".." })
        else { throw ProviderError.address }

        // URLComponents can drop an empty port or return nil for an overflowing port.
        // Reject an ambiguous authority before deriving the Keychain scope.
        let authority = raw.dropFirst(scheme.utf8.count + 3).prefix(while: { $0 != "/" })
        guard authority.lowercased() == host + (parts.port.map { ":\($0)" } ?? "") else {
            throw ProviderError.address
        }
        let loopback = ["127.0.0.1", "[::1]", "localhost"].contains(host)
        guard scheme == "https" || (loopback && scheme == "http") else { throw ProviderError.address }
        guard kind != .ollama || loopback else { throw ProviderError.localOnly }

        parts.scheme = scheme
        parts.host = host
        if parts.path.hasSuffix("/") { parts.path.removeLast() }
        guard let url = parts.url, !url.absoluteString.hasSuffix(":") else { throw ProviderError.address }
        self.base = url
        self.kind = kind
        self.isLoopback = loopback
    }

    static func validatedKey(_ value: String) throws -> String {
        let key = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, key.utf8.count <= 8192, key.utf8.allSatisfy({ (33...126).contains($0) })
        else { throw ProviderError.key }
        return key
    }

    func modelID(_ value: String) throws -> String {
        let id = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty, id.utf8.count <= 256, id.rangeOfCharacter(from: .controlCharacters) == nil
        else { throw ProviderError.model }
        if isLoopback
            && id.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).contains("cloud")
        {
            throw ProviderError.cloud
        }
        if kind == .ollama {
            guard id.utf8.allSatisfy({ $0.isASCIIModelCharacter }),
                id.split(separator: "/", omittingEmptySubsequences: false)
                    .allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." })
            else { throw ProviderError.model }
        }
        return id
    }
}

extension UInt8 {
    fileprivate var isASCIIModelCharacter: Bool {
        (65...90).contains(self) || (97...122).contains(self) || (48...57).contains(self)
            || "/:_-.".utf8.contains(self)
    }
}

/// These descriptions intentionally omit remote response bodies, URLs, and request contents.
enum ProviderError: LocalizedError, Equatable {
    case address, localOnly, key, model, cloud, vision, invalidSchema, tooLarge, incomplete, malformed
    case unavailable, timedOut, pullFailed, refused, unexpectedStream
    case modelCheckTimedOut, modelCheckInterrupted, replyTimedOut, replyInterrupted
    case reasoningLimit(canDisable: Bool)
    case status(Int)
    case busy(Int, seconds: Int?)
    case modelCheckGatewayTimeout, replyGatewayTimeout
    case modelListUnavailable(Int)
    case keychain(Int32)

    /// Failure to enumerate IDs does not establish whether a known model accepts chat.
    var forModelList: Self {
        guard case .status(let code) = self, [404, 405, 501].contains(code) else { return self }
        return .modelListUnavailable(code)
    }

    private static func waitMessage(code: Int, seconds: Int) -> String {
        let reason = code == 429 ? "Provider limit reached" : "Server temporarily unavailable"
        let delay = seconds == 1 ? "1 second" : "\(seconds) seconds"
        return "\(reason) (HTTP \(code)). The server suggests waiting \(delay)."
    }

    var errorDescription: String? {
        switch self {
        case .address: "Use an HTTPS base URL or HTTP on localhost, without credentials, query or fragment."
        case .localOnly: "Connect Ollama on this Mac using 127.0.0.1, localhost or [::1]."
        case .key: "Enter a valid API key for this endpoint."
        case .model: "Choose a valid model name."
        case .cloud: "Choose a downloaded model. Ollama cloud models are disabled."
        case .vision: "This model cannot read images. Use text or choose a vision model."
        case .invalidSchema: "The model output schema must be a JSON object."
        case .tooLarge: "The model request or response exceeded its size limit."
        case .incomplete: "The reply ended early. Shorten the request or try another model."
        case .reasoningLimit(true):
            "The model hit its limit while reasoning. In Models, try setting Reasoning to Disabled."
        case .reasoningLimit(false):
            "The model hit its limit while reasoning. Try another model."
        case .malformed: "No usable reply. Check the provider, base URL and model."
        case .unexpectedStream:
            "The server sent an event stream. Use an endpoint that supports non-streaming JSON replies."
        case .unavailable: "Couldn’t reach the model server. Check that it’s running and verify the base URL."
        case .timedOut: "The model server timed out. Try again or choose a smaller model."
        case .modelCheckTimedOut:
            "The model check timed out. It sent no prompt. Check the server, then use Refresh in Models."
        case .modelCheckInterrupted:
            "Connection lost during the model check. It sent no prompt. Try Refresh in Models."
        case .replyTimedOut:
            "The reply timed out. The server may still be working. Check its activity before resending."
        case .replyInterrupted:
            "Connection lost while waiting for a reply. Check server activity before resending."
        case .pullFailed: "Download interrupted. Check the model tag, connection and available disk space."
        case .refused: "The model declined this request."
        case .modelListUnavailable(let code):
            "Couldn’t list models (HTTP \(code)). Check the base URL or enter a chat model ID. Test model is optional."
        case .modelCheckGatewayTimeout:
            "Gateway timeout (HTTP 504). This model check sent no prompt. Check the server, then try Refresh."
        case .replyGatewayTimeout:
            "Gateway timeout (HTTP 504). The server may still be working. Check its activity before resending."
        case .busy(let code, nil):
            "Server temporarily unavailable (HTTP \(code)). Try again later."
        case .busy(let code, let seconds?):
            Self.waitMessage(code: code, seconds: seconds)
        case .status(let code):
            switch code {
            case 300..<400: "Redirect blocked. Enter the provider’s final base URL."
            case 400, 422: "Request rejected. Check the model’s input and context limits."
            case 401, 403: "Access denied. Check the API key and model permissions."
            case 404: "Endpoint or model missing. Check the base URL and installed models."
            case 413: "The provider rejected the size of this request."
            case 429: "Provider limit reached. Check your quota or retry later."
            case 500..<600: "Model server error (HTTP \(code)). Check model availability and memory."
            default: "The provider returned HTTP \(code)."
            }
        case .keychain(let code): "Keychain access failed (\(code)). Unlock your login keychain and try again."
        }
    }
}
