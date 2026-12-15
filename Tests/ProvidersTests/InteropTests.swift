import Foundation
import Testing

@testable import Providers

struct InteropTests {
    private func complete(_ kind: ProviderKind, _ response: String, maxTokens: Int = 512) async throws
        -> ModelReply
    {
        let mock = try await Fixture { request in
            if request.hasPrefix("POST /api/show ") { return .init(#"{"error":null}"#) }
            return .init(response)
        }
        defer { withExtendedLifetime(mock) {} }
        let client = try ModelClient(kind: kind, baseURL: mock.root)
        return try await client.complete(
            model: "demo", system: "Classify", prompt: "Next", schema: Data(#"{"type":"object"}"#.utf8),
            maxTokens: maxTokens)
    }

    @Test(arguments: ProviderKind.allCases)
    func providerErrorOverridesAllow(_ kind: ProviderKind) async throws {
        let fields: String
        switch kind {
        case .ollama:
            fields = #""message":{"content":"{\"verdict\":\"allow\"}"},"done":true,"done_reason":"stop""#
        case .openAI:
            fields = #""choices":[{"message":{"content":"{\"verdict\":\"allow\"}"},"finish_reason":"stop"}]"#
        case .anthropic:
            fields = #""content":[{"type":"text","text":"{\"verdict\":\"allow\"}"}],"stop_reason":"end_turn""#
        }
        for error in [#""private detail""#, #"{"message":"private detail"}"#] {
            await #expect(throws: ProviderError.malformed) {
                try await complete(kind, #"{"error":\#(error),\#(fields)}"#)
            }
        }
        let answer = try await complete(kind, #"{"error":null,\#(fields)}"#)
        #expect(answer.text == #"{"verdict":"allow"}"#)
    }

    @Test func ollamaShowErrorStopsBeforeSendingContext() async throws {
        let mock = try await Fixture { request in
            if request.hasPrefix("POST /api/show ") {
                return .init(#"{"error":"private detail","capabilities":["vision"]}"#)
            }
            return .init(#"{"message":{"content":"ok"},"done":true,"done_reason":"stop"}"#)
        }
        let client = try ModelClient(kind: .ollama, baseURL: mock.root)
        await #expect(throws: ProviderError.malformed) {
            try await client.complete(model: "demo", system: "Classify", prompt: "Next", jpeg: Data([1]))
        }
        #expect(mock.requests.count == 1)
        #expect(mock.requests.first?.hasPrefix("POST /api/show ") == true)
    }

    @Test(arguments: ProviderKind.allCases)
    func providerErrorOverridesModelList(_ kind: ProviderKind) async throws {
        let mock = try await Fixture { _ in
            .init(#"{"error":"private detail","models":[{"name":"demo"}],"data":[{"id":"demo"}]}"#)
        }
        defer { withExtendedLifetime(mock) {} }
        let client = try ModelClient(kind: kind, baseURL: mock.root)
        await #expect(throws: ProviderError.malformed) { try await client.models() }
    }

    @Test(arguments: ProviderKind.allCases)
    func invalidSchemaStopsBeforeSending(_ kind: ProviderKind) async throws {
        let mock = try await Fixture { _ in .init("{}", status: 400) }
        let client = try ModelClient(kind: kind, baseURL: mock.root)
        await #expect(throws: ProviderError.invalidSchema) {
            try await client.complete(
                model: "demo", system: "Classify", prompt: "Next", schema: Data("[]".utf8))
        }
        #expect(mock.requests.isEmpty)
    }

    @Test(arguments: [
        #"{"message":{"content":"{\"verdict\":\"allow\"}"},"finish_reason":null}"#,
        #"{"message":{"content":"{\"verdict\":\"allow\"}"}}"#,
    ])
    func chatRequiresFinalChoice(_ choice: String) async {
        await #expect(throws: ProviderError.incomplete) {
            try await complete(.openAI, #"{"choices":[\#(choice)]}"#)
        }
    }

    @Test func chatCannotChooseBetweenConflictingReplies() async {
        let reply = """
            {"choices":[
              {"message":{"content":"allow"},"finish_reason":"stop"},
              {"message":{"content":"block"},"finish_reason":"stop"}
            ]}
            """
        await #expect(throws: ProviderError.malformed) { try await complete(.openAI, reply) }
    }

    @Test(
        arguments: [ProviderKind.openAI, .ollama],
        [
            #""tool_calls":[{"function":{"name":"next"}}]"#, #""function_call":{"name":"next"}"#,
            #""role":"user""#,
        ])
    func chatRejectsUnexpectedMessages(_ kind: ProviderKind, field: String) async {
        let message = #"{"content":"{\"verdict\":\"allow\"}",\#(field)}"#
        let reply =
            kind == .ollama
            ? #"{"message":\#(message),"done":true,"done_reason":"stop"}"#
            : #"{"choices":[{"message":\#(message),"finish_reason":"stop"}]}"#
        await #expect(throws: ProviderError.malformed) { try await complete(kind, reply) }
    }

    @Test func ollamaPreservesContextThroughGeneration() async throws {
        let mock = try await Fixture { request in
            if request.hasPrefix("POST /api/show ") { return .init(#"{"capabilities":["completion"]}"#) }
            return .init(#"{"message":{"content":"ok"},"done":true,"done_reason":"stop","eval_count":2}"#)
        }
        let client = try ModelClient(kind: .ollama, baseURL: mock.root)
        let reply = try await client.complete(model: "demo", system: "Answer", prompt: "Go", maxTokens: 2)
        #expect(reply.text == "ok")
        let chat = try #require(mock.requests.last)
        #expect(chat.contains(#""truncate":false"#))
        #expect(chat.contains(#""shift":false"#))
    }

    @Test(arguments: [
        #""done":false,"done_reason":"stop""#,
        #""done":true,"done_reason":"length""#,
        #""done":true,"eval_count":512"#,
        #""done":true"#,
    ])
    func ollamaNeedsEvidenceOfCompletion(_ fields: String) async {
        let reply = #"{"message":{"content":"{\"verdict\":\"allow\"}"},\#(fields)}"#
        await #expect(throws: ProviderError.incomplete) { try await complete(.ollama, reply) }
    }

    @Test(arguments: ["stop_sequence", "max_tokens", "model_context_window_exceeded", "pause_turn", "tool_use"])
    func messagesRequireNaturalStop(_ reason: String) async {
        let reply = #"{"content":[{"type":"text","text":"ok"}],"stop_reason":"\#(reason)"}"#
        await #expect(throws: ProviderError.incomplete) { try await complete(.anthropic, reply) }
    }

    @Test(arguments: [#"{"type":"text"}"#, #"{"type":"tool_use","name":"unexpected"}"#])
    func messagesCannotSilentlyDropBlocks(_ block: String) async {
        let reply = #"{"content":[{"type":"text","text":"ok"},\#(block)],"stop_reason":"end_turn"}"#
        await #expect(throws: ProviderError.malformed) { try await complete(.anthropic, reply) }
    }

    @Test func messagesRejectUserReply() async {
        let reply = #"{"role":"user","content":[{"type":"text","text":"ok"}],"stop_reason":"end_turn"}"#
        await #expect(throws: ProviderError.malformed) { try await complete(.anthropic, reply) }
    }

    @Test(arguments: [
        (ProviderKind.openAI, #"{"choices":[{"message":{"refusal":"no"},"finish_reason":"stop"}]}"#),
        (.openAI, #"{"choices":[{"message":{"content":"ok"},"finish_reason":"content_filter"}]}"#),
        (.anthropic, #"{"content":[{"type":"text","text":"ok"}],"stop_reason":"refusal"}"#),
        (.ollama, #"{"message":{"content":"ok","refusal":"no"},"done":true,"done_reason":"stop"}"#),
    ])
    func refusalsStayDistinct(_ kind: ProviderKind, reply: String) async {
        await #expect(throws: ProviderError.refused) { try await complete(kind, reply) }
    }

    @Test(arguments: [
        (
            ProviderKind.openAI,
            #"{"choices":[{"message":{"content":"{}","tool_calls":[]},"finish_reason":"stop"}]}"#
        ),
        (
            .anthropic,
            #"{"content":[{"type":"redacted_thinking"},{"type":"text","text":"{}"}],"stop_reason":"end_turn"}"#
        ),
        (.ollama, #"{"message":{"role":"assistant","content":"{}"},"done":true,"done_reason":"stop"}"#),
    ])
    func finalReplyCanOmitUsage(_ kind: ProviderKind, reply: String) async throws {
        let answer = try await complete(kind, reply)
        #expect(answer.text == "{}" && answer.inputTokens == 0 && answer.outputTokens == 0)
    }

    @Test(arguments: ProviderKind.allCases)
    func reportedOutputMustFitRequest(_ kind: ProviderKind) async throws {
        let reply: String
        switch kind {
        case .ollama:
            reply = #"{"message":{"content":"{}"},"done":true,"done_reason":"stop","eval_count":513}"#
        case .openAI:
            reply =
                #"{"choices":[{"message":{"content":"{}"},"finish_reason":"stop"}],"usage":{"completion_tokens":513}}"#
        case .anthropic:
            reply =
                #"{"content":[{"type":"text","text":"{}"}],"stop_reason":"end_turn","usage":{"output_tokens":513}}"#
        }
        await #expect(throws: ProviderError.tooLarge) { try await complete(kind, reply) }
        let accepted = try await complete(kind, reply, maxTokens: 513)
        #expect(accepted.text == "{}" && accepted.outputTokens == 513)
    }
}
