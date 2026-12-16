import Foundation

/// Chat Completions servers differ in how they handle optional reasoning parameters.
public enum Reasoning: String, Codable, CaseIterable, Sendable {
    case automatic, disabled, serverDefault

    fileprivate func requestsNone(model: String, local: Bool, luna: Bool) -> Bool {
        switch self {
        case .disabled: return true
        case .serverDefault: return false
        case .automatic:
            if luna { return true }
            guard local else { return false }
            // Common IDs include qwen3.5:2b, Qwen/Qwen3-8B and mlx-community/Qwen3-VL-4B.
            let words = model.lowercased().split { !$0.isLetter && !$0.isNumber }
            return words.contains("qwen3") || words.contains("qwen3vl")
                || zip(words, words.dropFirst()).contains { $0 == "qwen" && $1 == "3" }
        }
    }
}

public struct ModelReply: Sendable, Equatable {
    public let text: String
    /// Zero when an upstream server omits usage.
    public let inputTokens, outputTokens: Int

    fileprivate init(_ text: String?, input: Int?, output: Int?, maxTokens: Int) throws {
        let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines)
        try Task.checkCancellation()
        guard let text = trimmed, !text.isEmpty else { throw ProviderError.malformed }
        guard text.utf8.count <= 65_536, (0...100_000_000).contains(input ?? 0),
            (0...maxTokens).contains(output ?? 0)
        else { throw ProviderError.tooLarge }
        self.text = text
        self.inputTokens = input ?? 0
        self.outputTokens = output ?? 0
    }
}

/// Stateless, cancellable requests. The caller explicitly supplies credentials and selects which
/// context may be sent. There is no automatic fallback to another model or server.
public struct ModelClient: Sendable, CustomDebugStringConvertible {
    private let server: Transport
    private let reasoning: Reasoning
    public var debugDescription: String { "ModelClient(\(server.endpoint.kind.rawValue))" }

    /// Describes the first hop only. A local OpenAI-compatible proxy can have its own upstream.
    public var isLoopback: Bool { server.endpoint.isLoopback }

    /// Only the validated host and a non-default port belong on a consent prompt.
    public var displayHost: String {
        let base = server.endpoint.base
        guard let host = base.host else { return "Invalid address" }
        if let port = base.port, port != (base.scheme == "https" ? 443 : 80) {
            return "\(host):\(port)"
        }
        return host
    }

    /// Base URLs include the API version for OpenAI-compatible and Anthropic servers.
    /// Native Ollama takes the local origin, e.g. http://127.0.0.1:11434.
    public init(kind: ProviderKind, baseURL: String, key: String? = nil, reasoning: Reasoning = .automatic)
        throws
    {
        let endpoint = try Endpoint(kind: kind, baseURL: baseURL)
        self.reasoning = reasoning
        server = Transport(
            endpoint: endpoint, key: try key.flatMap { $0.isEmpty ? nil : try Endpoint.validatedKey($0) })
    }

    package static func isRefusal(_ error: any Error) -> Bool {
        (error as? ProviderError) == .refused
    }

    /// Check a proposed selection without credentials, discovery or a request.
    package func validatedModelID(_ value: String) throws -> String {
        try server.endpoint.modelID(value)
    }

    /// A supplied schema must be a JSON object. Native Ollama receives the schema and hosted
    /// GPT-6 Luna uses JSON mode. Callers must validate every reply before interpreting actions.
    public func complete(
        model: String, system: String, prompt: String, jpeg: Data? = nil,
        schema: Data? = nil, maxTokens: Int = 1024
    ) async throws -> ModelReply {
        try Task.checkCancellation()
        let model = try validatedModelID(model)
        guard (1...32_768).contains(maxTokens), system.utf8.count + prompt.utf8.count <= 262_144,
            jpeg?.count ?? 0 <= 5 * 1024 * 1024, schema?.count ?? 0 <= 131_072
        else { throw ProviderError.tooLarge }

        let format = try schema.map { data in
            guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw ProviderError.invalidSchema
            }
            return object
        }
        let image = jpeg?.base64EncodedString()
        var user: [String: Any] = ["role": "user", "content": prompt]
        let instruction = ["role": "system", "content": system]
        var payload: [String: Any] = ["model": model, "stream": false]
        switch server.endpoint.kind {
        case .ollama:
            payload["format"] = format
            // A cloud stub might have been renamed since model selection. Check before sending
            // prompts or images, using only the model ID.
            let info: OllamaInfo = try await server.fetch(
                server.request("api/show", body: ["model": model]), for: .modelCheck)
            if info.remote { throw ProviderError.cloud }
            if let capabilities = info.capabilities {
                if image != nil && !capabilities.contains("vision") { throw ProviderError.vision }
                if capabilities.contains("thinking") { payload["think"] = false }
            }
            if let image { user["images"] = [image] }
            payload["messages"] = [instruction, user]
            payload["options"] = [
                "temperature": 0, "num_predict": maxTokens, "num_ctx": max(8192, maxTokens + 4096),
            ]
            // Keep the prompt intact both on input and when generation fills the context.
            payload["truncate"] = false
            payload["shift"] = false
            let reply: OllamaReply = try await server.fetch(
                server.request("api/chat", body: payload), for: .generation)
            if reply.message.refusal != nil { throw ProviderError.refused }
            // When done_reason is absent, require a positive count below the generation limit.
            let belowLimit = (1..<maxTokens).contains(reply.evalCount ?? 0)
            guard reply.done, reply.doneReason == "stop" || (reply.doneReason == nil && belowLimit) else {
                throw ProviderError.incomplete
            }
            return try ModelReply(
                reply.message.assistantText(), input: reply.promptEvalCount, output: reply.evalCount,
                maxTokens: maxTokens)

        case .openAI:
            let request = try chatRequest(
                model: model, system: system, prompt: prompt, image: image,
                json: format != nil, maxTokens: maxTokens)
            let reply: OpenAIReply = try await server.fetch(request, for: .generation)
            guard reply.choices.count == 1, let choice = reply.choices.first else {
                throw ProviderError.malformed
            }
            if choice.message.refusal != nil || choice.finishReason == "content_filter" {
                throw ProviderError.refused
            }
            if choice.reasoningLimit {
                let canDisable =
                    server.endpoint.base.host != "api.openai.com"
                    && !reasoning.requestsNone(model: model, local: isLoopback, luna: false)
                throw ProviderError.reasoningLimit(canDisable: canDisable)
            }
            guard choice.finishReason == "stop" else { throw ProviderError.incomplete }
            return try ModelReply(
                choice.message.assistantText(), input: reply.usage?.promptTokens,
                output: reply.usage?.completionTokens, maxTokens: maxTokens
            )

        case .anthropic:
            if let image {
                user["content"] =
                    [
                        [
                            "type": "image",
                            "source": ["type": "base64", "media_type": "image/jpeg", "data": image],
                        ],
                        ["type": "text", "text": prompt],
                    ] as [[String: Any]]
            }
            payload["system"] = system
            payload["messages"] = [user]
            payload["max_tokens"] = maxTokens
            let reply: ClaudeReply = try await server.fetch(
                server.request("messages", body: payload), for: .generation)
            if reply.stopReason == "refusal" { throw ProviderError.refused }
            // We never supply custom stop sequences.
            guard reply.stopReason == "end_turn" else { throw ProviderError.incomplete }
            guard reply.role == nil || reply.role == "assistant" else { throw ProviderError.malformed }
            let text = try reply.content.compactMap { block -> String? in
                if block.type == "thinking" || block.type == "redacted_thinking" { return nil }
                guard block.type == "text", let text = block.text else { throw ProviderError.malformed }
                return text
            }.joined(separator: "\n")
            return try ModelReply(
                text, input: reply.usage?.inputTokens, output: reply.usage?.outputTokens, maxTokens: maxTokens)
        }
    }

    func chatRequest(
        model: String, system: String, prompt: String, image: String?, json: Bool, maxTokens: Int
    ) throws -> URLRequest {
        let hosted = server.endpoint.base.host == "api.openai.com"
        let luna = hosted && model == "gpt-6-luna"
        var user: [String: Any] = ["role": "user", "content": prompt]
        if let image {
            user["content"] =
                [
                    ["type": "text", "text": prompt],
                    ["type": "image_url", "image_url": ["url": "data:image/jpeg;base64,\(image)"]],
                ] as [[String: Any]]
        }
        // Hosted JSON mode requires an explicit JSON instruction, even when the classifier
        // prompt already contains example objects.
        let needsJSON = luna && json
        let content = needsJSON && !system.contains("JSON") ? system + "\nReturn one JSON object." : system
        let instruction = ["role": luna ? "developer" : "system", "content": content]
        var payload: [String: Any] = ["model": model, "stream": false, "messages": [instruction, user]]
        // LM Studio, llama.cpp and many compatible local servers accept the older field.
        payload[hosted ? "max_completion_tokens" : "max_tokens"] = maxTokens
        if reasoning.requestsNone(model: model, local: isLoopback, luna: luna) {
            payload["reasoning_effort"] = "none"
        }
        if needsJSON { payload["response_format"] = ["type": "json_object"] }
        return try server.request("chat/completions", body: payload)
    }

    /// Lists available IDs. Providers can also advertise non-chat models.
    public func models() async throws -> [String] {
        let names: [String]
        switch server.endpoint.kind {
        case .ollama:
            let result: OllamaList = try await server.fetch(server.request("api/tags"), for: .modelCheck)
            names = result.models.filter { !$0.remote }.compactMap { $0.name ?? $0.model }
        case .anthropic, .openAI:
            do {
                let result: ModelList = try await server.fetch(server.request("models"), for: .modelCheck)
                names = result.data.map(\.id)
            } catch let error as ProviderError {
                throw error.forModelList
            }
        }
        return Set(names.compactMap { try? server.endpoint.modelID($0) }).sorted()
    }

    /// Only the model management UI calls this after a separate confirmation.
    public func remove(model: String) async throws {
        guard server.endpoint.kind == .ollama, server.endpoint.isLoopback else { throw ProviderError.localOnly }
        let name = try server.endpoint.modelID(model)
        var request = try server.request("api/delete", body: ["model": name])
        request.httpMethod = "DELETE"
        try await server.send(request)
    }

    /// Instruct the local daemon to pull a model from its registry. Cancel the calling task to
    /// disconnect. Ollama owns partial files and may continue a download shared by other clients.
    public func pull(
        model: String, progress: @escaping @Sendable (PullProgress) -> Void
    ) async throws {
        guard server.endpoint.kind == .ollama else { throw ProviderError.localOnly }
        let name = try server.endpoint.modelID(model)
        let request = try server.request("api/pull", body: ["model": name, "stream": true])
        try await server.download(request, progress: progress)
    }
}

// Even HTTP 200 can carry a provider error alongside plausible content. Never? accepts
// absent and null fields only. Transport maps other values to a generic malformed reply.
private struct ModelList: Decodable {
    struct Entry: Decodable { let id: String }
    let error: Never?
    let data: [Entry]
}

private struct OllamaList: Decodable {
    let error: Never?
    let models: [OllamaInfo]
}

private struct OllamaInfo: Decodable {
    let error: Never?
    let name, model, remoteModel, remoteHost: String?
    let capabilities: [String]?
    var remote: Bool { !(remoteModel ?? "").isEmpty || !(remoteHost ?? "").isEmpty }
}

private struct ChatMessage: Decodable {
    // No tools were offered. Only the presence of a call matters.
    private struct Call: Decodable {}
    private let role, content: String?
    private let toolCalls: [Call]?
    private let functionCall: Call?
    let refusal: String?

    func assistantText() throws -> String? {
        guard role == nil || role == "assistant", (toolCalls ?? []).isEmpty, functionCall == nil else {
            throw ProviderError.malformed
        }
        return content
    }
}

private struct OllamaReply: Decodable {
    let error: Never?
    let message: ChatMessage
    let done: Bool
    let doneReason: String?
    let promptEvalCount, evalCount: Int?
}

private struct OpenAIReply: Decodable {
    struct Choice: Decodable {
        let message: ChatMessage
        let finishReason: String?
        let reasoningLimit: Bool

        private enum Keys: String, CodingKey { case message, finishReason }
        private enum ReasoningField: String, CodingKey, CaseIterable { case reasoning, reasoningContent }

        init(from decoder: Decoder) throws {
            let choice = try decoder.container(keyedBy: Keys.self)
            message = try choice.decode(ChatMessage.self, forKey: .message)
            finishReason = try choice.decodeIfPresent(String.self, forKey: .finishReason)
            // Only inspect Ollama and llama.cpp extensions on an empty length stop.
            // Never retain reasoning or treat it as an answer.
            guard finishReason == "length", message.refusal == nil,
                let text = try? message.assistantText() ?? "", text.allSatisfy(\.isWhitespace)
            else {
                reasoningLimit = false
                return
            }
            let fields = try choice.nestedContainer(keyedBy: ReasoningField.self, forKey: .message)
            reasoningLimit = ReasoningField.allCases.contains { key in
                guard let value = try? fields.decode(String.self, forKey: key) else { return false }
                return value.contains { !$0.isWhitespace }
            }
        }
    }
    struct Usage: Decodable { let promptTokens, completionTokens: Int? }
    let error: Never?
    let choices: [Choice]
    let usage: Usage?
}

private struct ClaudeReply: Decodable {
    struct Block: Decodable {
        let type: String
        let text: String?
    }
    struct Usage: Decodable { let inputTokens, outputTokens: Int? }
    let error: Never?
    let role: String?
    let content: [Block]
    let stopReason: String
    let usage: Usage?
}
