import Foundation
import Testing

@testable import Providers

struct ReasoningFeedbackTests {
    @Test(arguments: [
        (Reasoning.serverDefault, "qwen3.5:2b", false, #""content":"","reasoning":"private thoughts""#),
        (.automatic, "custom", false, #""content":null,"reasoning_content":"private thoughts""#),
        (.automatic, "qwen3.5:2b", true, #""content":"","reasoning":"private thoughts""#),
        (.disabled, "custom", true, #""content":" ","reasoning_content":"private thoughts""#),
    ])
    func reasoningLimitRespectsRequestedEffort(
        _ setting: Reasoning, _ model: String, _ direct: Bool, _ fields: String
    ) async throws {
        let mock = try await Fixture { _ in
            .init(
                """
                {"choices":[{"finish_reason":"length","message":{"role":"assistant",
                \(fields)}}],"usage":{"completion_tokens":2048}}
                """)
        }
        let client = try ModelClient(kind: .openAI, baseURL: mock.root + "/v1", reasoning: setting)
        do {
            _ = try await client.complete(model: model, system: "Answer", prompt: "Go", maxTokens: 2048)
            Issue.record("Accepted an unfinished reply")
        } catch let error as ProviderError {
            let message = error.localizedDescription
            #expect(message.contains("while reasoning"))
            #expect(message.contains("Disabled") == !direct)
            #expect(message.contains("another model") == direct)
            #expect(!message.contains("private thoughts"))
        }
        #expect(mock.requests.count == 1)
        let request = try #require(mock.requests.first)
        #expect(request.hasPrefix("POST /v1/chat/completions "))
        #expect(request.contains(#""reasoning_effort":"none""#) == direct)
    }

    @Test(arguments: [
        ("length", #"{"content":"allow","reasoning":"steps"}"#, ProviderError.incomplete),
        ("length", #"{"content":null,"reasoning":"  ","reasoning_content":null}"#, .incomplete),
        ("length", #"{"content":"","reasoning":{"mode":"on"}}"#, .incomplete),
        ("length", #"{"role":"user","reasoning":"steps"}"#, .incomplete),
        ("length", #"{"tool_calls":[{}],"reasoning":"steps"}"#, .incomplete),
        ("length", #"{"refusal":"no","reasoning":"steps"}"#, .refused),
        ("stop", #"{"content":"","reasoning":"allow"}"#, .malformed),
        ("content_filter", #"{"reasoning":"allow"}"#, .refused),
        ("tool_calls", #"{"reasoning":"allow"}"#, .incomplete),
    ])
    func otherFailuresKeepTheirOriginalMeaning(
        _ reason: String, _ message: String, _ expected: ProviderError
    ) async throws {
        let mock = try await Fixture { _ in
            .init(#"{"choices":[{"finish_reason":"\#(reason)","message":\#(message)}]}"#)
        }
        let client = try ModelClient(kind: .openAI, baseURL: mock.root)
        await #expect(throws: expected) {
            try await client.complete(model: "other", system: "Classify", prompt: "Go", maxTokens: 512)
        }
        #expect(mock.requests.count == 1)
    }

    @Test func stopDuringStalledReplyLeavesNextRequestIndependent() async throws {
        let received = AsyncStream<Void>.makeStream()
        let mock = try await Fixture { request in
            if request.contains("stale-marker") {
                received.continuation.yield(())
                return .init(
                    #"{"choices":[{"finish_reason":"length","message":{"reasoning":"private"}}]}"#,
                    stall: true)
            }
            return .init(
                #"{"choices":[{"finish_reason":"stop","message":{"content":"fresh","reasoning":{}}}]}"#)
        }
        let client = try ModelClient(kind: .openAI, baseURL: mock.root)
        let pending = Task {
            defer { received.continuation.finish() }
            return try await client.complete(model: "demo", system: "Answer", prompt: "stale-marker")
        }
        var iterator = received.stream.makeAsyncIterator()
        let started: Void? = await iterator.next()
        try #require(started != nil)
        let when = ContinuousClock.now
        pending.cancel()
        await #expect(throws: CancellationError.self) { try await pending.value }
        #expect(when.duration(to: .now) < .seconds(2))

        let reply = try await client.complete(model: "demo", system: "Answer", prompt: "New request")
        #expect(reply.text == "fresh")
        #expect(mock.requests.count == 2)
        let last = try #require(mock.requests.last)
        #expect(last.contains("New request") && !last.contains("stale-marker"))
    }
}
