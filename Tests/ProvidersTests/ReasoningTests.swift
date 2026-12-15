import Foundation
import Testing

@testable import Providers

struct ReasoningTests {
    // Inspect serialized requests without starting a server or sending credentials.
    private func body(
        _ model: String, at url: String = "http://127.0.0.1:1234/v1",
        reasoning: Reasoning = .automatic
    ) throws -> [String: Any] {
        let client = try ModelClient(kind: .openAI, baseURL: url, key: "fixture-only", reasoning: reasoning)
        let request = try client.chatRequest(
            model: model, system: "Return a verdict.", prompt: "Scroll down",
            image: nil, json: true, maxTokens: 512)
        let bytes = try #require(request.httpBody)
        return try #require(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
    }

    @Test(arguments: ["qwen3.5:2b", "Qwen/Qwen3-8B", "mlx-community/Qwen3-VL-4B", "Qwen-3.5-2B"])
    func localQwenRequestsDirectReplies(_ id: String) throws {
        let payload = try body(id)
        #expect(payload["reasoning_effort"] as? String == "none")
        #expect(payload["max_tokens"] as? Int == 512)
        #expect(payload["response_format"] == nil)
        #expect(try body(id, reasoning: .serverDefault)["reasoning_effort"] == nil)
    }

    @Test func automaticLeavesOtherServersAlone() throws {
        #expect(try body("qwen3.5:2b", at: "https://example.invalid/v1")["reasoning_effort"] == nil)
        for id in ["qwen2.5", "qwen30", "model", "gpt-6-luna"] {
            #expect(try body(id)["reasoning_effort"] == nil)
        }
        let disabled = try body("custom", at: "https://example.invalid/v1", reasoning: .disabled)
        #expect(disabled["reasoning_effort"] as? String == "none")
    }

    @Test func hostedClassifierMeetsJSONModeRequirement() throws {
        let payload = try body("gpt-6-luna", at: ProviderKind.openAI.defaultURL, reasoning: .serverDefault)
        let messages = try #require(payload["messages"] as? [[String: String]])
        #expect(messages.first?["content"]?.contains("JSON") == true)
        #expect((payload["response_format"] as? [String: String])?["type"] == "json_object")
        #expect(payload["reasoning_effort"] == nil)
        #expect(payload["max_completion_tokens"] as? Int == 512)
    }
}
