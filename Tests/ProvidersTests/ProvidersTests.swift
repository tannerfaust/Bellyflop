import Foundation
import Testing
import os

@testable import Providers

struct ProvidersTests {
    @Test(arguments: [
        "http://localhost.evil.test/v1", "http://127.0.0.1@other.test", "file:///tmp/a", "http://192.168.1.9",
        "https://user:pw@other.test", "https://other.test?a=key", "https://other.test/#token",
        "http://[::2]", "http://127.0.0.1:0/", "http://localhost:65536", "https://example.test/%2e%2e/v1",
        "https://example.test/../v1", "http://localhost%2Eevil.test", "http://localhost\\@evil.test",
        "http://localhost:/v1", "https://example.test:99999999999999999999999999999",
    ])
    func rejectsAmbiguousOrInsecureAddresses(_ address: String) {
        #expect(throws: ProviderError.address) { try ModelClient(kind: .openAI, baseURL: address) }
    }

    @Test func endpointAndSecretIsolation() throws {
        for local in ["http://[::1]:11434", "http://LOCALHOST:1234/", "http://127.0.0.1:8080/v1"] {
            #expect(try ModelClient(kind: .openAI, baseURL: local).isLoopback)
        }
        #expect(throws: ProviderError.localOnly) {
            try ModelClient(kind: .ollama, baseURL: "https://ollama.com")
        }
        #expect(throws: ProviderError.key) {
            try ModelClient(kind: .openAI, baseURL: "https://example.test", key: "demo\nBad: value")
        }
        let client = try ModelClient(
            kind: .openAI, baseURL: ProviderKind.openAI.defaultURL, key: "fixture-string")
        #expect(!client.isLoopback)
        #expect(!String(reflecting: client).contains("fixture-string"))
    }

    @Test func ollamaShapeAndUsage() async throws {
        let mock = try await Fixture { request in
            if request.hasPrefix("POST /api/show ") { return .init(#"{"capabilities":["vision","thinking"]}"#) }
            return .init(#"{"message":{"content":"ok"},"done":true,"eval_count":2,"prompt_eval_count":40}"#)
        }
        let client = try ModelClient(kind: .ollama, baseURL: mock.root)
        let reply = try await client.complete(
            model: "demo:2b", system: "sys", prompt: "synthetic", jpeg: Data([1, 2]),
            schema: Data(#"{"type":"object"}"#.utf8), maxTokens: 128
        )
        #expect(reply.text == "ok" && reply.inputTokens == 40 && reply.outputTokens == 2)
        #expect(mock.requests.count == 2)
        #expect(mock.requests.first?.contains("synthetic") == false)
        let request = try #require(mock.requests.last)
        #expect(request.hasPrefix("POST /api/chat "))
        #expect(request.contains(#""images":["AQI="]"#))
        #expect(request.contains(#""format":{"type":"object"}"#))
        #expect(request.contains(#""think":false"#))
        #expect(request.contains(#""num_predict":128"#))
        #expect(!request.lowercased().contains("authorization:"))
    }

    @Test func cloudAndVisionPreflight() async throws {
        let mock = try await Fixture { req in
            if req.contains("alias") { return .init(#"{"remote_host":"remote.test"}"#) }
            if req.hasPrefix("POST") { return .init(#"{"capabilities":["completion"]}"#) }
            return .init(
                #"{"models":[{"name":"a"},{"model":"b"},{"model":"a"},{"name":"c:cloud"},{"name":"d","remote_model":"renamed"}]}"#
            )
        }
        let client = try ModelClient(kind: .ollama, baseURL: mock.root)
        #expect(try await client.models() == ["a", "b"])
        for tag in ["demo:cloud", "demo:7b-cloud", "demo:8b:CLOUD"] {
            await #expect(throws: ProviderError.cloud) { try await client.pull(model: tag) { _ in } }
        }
        await #expect(throws: ProviderError.cloud) {
            try await client.complete(model: "alias", system: "sys", prompt: "do not send")
        }
        await #expect(throws: ProviderError.vision) {
            try await client.complete(model: "a", system: "sys", prompt: "do not send", jpeg: Data([0]))
        }
        #expect(mock.requests.count == 3)
        #expect(mock.requests.allSatisfy { !$0.contains("do not send") })
    }

    @Test func openAICompatible() async throws {
        let mock = try await Fixture { request in
            if request.hasPrefix("GET") { return .init(#"{"data":[{"id":"b"},{"id":"a"}]}"#) }
            return .init(
                #"{"choices":[{"message":{"content":"ok"},"finish_reason":"stop"}],"usage":{"prompt_tokens":9,"completion_tokens":1}}"#
            )
        }
        let client = try ModelClient(kind: .openAI, baseURL: mock.root + "/v1/", key: "fixture-token")
        #expect(try await client.models() == ["a", "b"])
        let reply = try await client.complete(model: "a", system: "sys", prompt: "set", jpeg: Data([1, 2]))
        #expect(reply.text == "ok" && reply.inputTokens == 9 && reply.outputTokens == 1)
        let request = try #require(mock.requests.last)
        #expect(request.hasPrefix("POST /v1/chat/completions "))
        #expect(request.contains("data:image/jpeg;base64,AQI="))
        #expect(request.lowercased().contains("authorization: bearer fixture-token"))
        #expect(request.contains(#""max_tokens":1024"#))
    }

    @Test func hostedOpenAIOptionsWithoutNetwork() throws {
        let client = try ModelClient(
            kind: .openAI, baseURL: ProviderKind.openAI.defaultURL, key: "fixture-only")
        let request = try client.chatRequest(
            model: "gpt-6-luna", system: "Use JSON", prompt: "go",
            image: nil, json: true, maxTokens: 160)
        let body = String(decoding: try #require(request.httpBody), as: UTF8.self)
        #expect(body.contains(#""reasoning_effort":"none""#))
        #expect(body.contains(#""response_format":{"type":"json_object"}"#))
        #expect(body.contains(#""role":"developer""#))
        #expect(body.contains(#""max_completion_tokens":160"#))
        #expect(!body.contains("fixture-only"))
    }

    @Test func anthropicMessages() async throws {
        let mock = try await Fixture { request in
            if request.hasPrefix("GET") { return .init(#"{"data":[{"id":"claude"}]}"#) }
            return .init(
                #"{"content":[{"type":"thinking"},{"type":"text","text":"answer"}],"stop_reason":"end_turn","usage":{"input_tokens":3,"output_tokens":4}}"#
            )
        }
        let client = try ModelClient(kind: .anthropic, baseURL: mock.root + "/v1", key: "fixture-claude")
        #expect(try await client.models() == ["claude"])
        let reply = try await client.complete(model: "claude", system: "sys", prompt: "go", jpeg: Data([1, 2]))
        #expect(reply.text == "answer" && reply.inputTokens == 3 && reply.outputTokens == 4)
        let request = try #require(mock.requests.last)
        #expect(request.hasPrefix("POST /v1/messages "))
        #expect(request.lowercased().contains("anthropic-version:"))
        #expect(request.lowercased().contains("authorization: bearer fixture-claude"))
        #expect(request.contains(#""media_type":"image/jpeg""#))
        #expect(request.contains(#""system":"sys""#))
    }

    @Test func refusesRedirectWithoutLeaking() async throws {
        let other = try await Fixture { _ in .init("sensitive") }
        let mock = try await Fixture { _ in
            .init("", status: 307, header: "Location: \(other.root)/capture\r\n")
        }
        let client = try ModelClient(kind: .openAI, baseURL: mock.root, key: "fixture-token")
        await #expect(throws: ProviderError.status(307)) {
            try await client.complete(model: "a", system: "sys", prompt: "sensitive")
        }
        #expect(other.requests.isEmpty)
    }

    @Test func rejectsIncompleteAndOversizedResponses() async throws {
        let mock = try await Fixture { request in
            if request.hasPrefix("GET") { return .init("", status: 401) }
            if request.contains("huge") { return .init(String(repeating: "x", count: 2_100_000)) }
            return .init(#"{"choices":[{"message":{"content":"partial"},"finish_reason":"length"}]}"#)
        }
        let client = try ModelClient(kind: .openAI, baseURL: mock.root)
        await #expect(throws: ProviderError.status(401)) { try await client.models() }
        await #expect(throws: ProviderError.incomplete) {
            try await client.complete(model: "a", system: "sys", prompt: "short")
        }
        await #expect(throws: ProviderError.tooLarge) {
            try await client.complete(model: "a", system: "sys", prompt: "huge")
        }
    }

    @Test func pullProgressAndTruncatedStream() async throws {
        let mock = try await Fixture { request in
            if request.contains("truncated") { return .init(#"{"status":"pulling manifest"}"#) }
            if request.contains("bad") { return .init(#"{"error":"private server text"}"#) }
            return .init(
                """
                {"status":"pulling manifest"}
                {"status":"pulling layer","total":8000000000,"completed":4000000000}
                {"status":"success"}
                """)
        }
        let client = try ModelClient(kind: .ollama, baseURL: mock.root)
        let progress = OSAllocatedUnfairLock(initialState: [PullProgress]())
        try await client.pull(model: "a") { item in progress.withLock { $0.append(item) } }
        #expect(progress.withLock { $0.map(\.fraction) } == [nil, 0.5, 1])
        #expect(mock.requests.first?.hasPrefix("POST /api/pull ") == true)
        for name in ["truncated", "bad"] {
            await #expect(throws: ProviderError.pullFailed) { try await client.pull(model: name) { _ in } }
        }
    }

    @Test func cancelWhileReadingProgress() async throws {
        let mock = try await Fixture { _ in .init("{\"status\":\"pulling manifest\"}\n", stall: true) }
        let client = try ModelClient(kind: .ollama, baseURL: mock.root)
        let stream = AsyncStream<Void>.makeStream()
        let job = Task {
            defer { stream.continuation.finish() }
            try await client.pull(model: "a") { _ in stream.continuation.yield(()) }
        }
        var next = stream.stream.makeAsyncIterator()
        let signal: Void? = await next.next()
        #expect(signal != nil)
        let when = ContinuousClock.now
        job.cancel()
        await #expect(throws: CancellationError.self) { try await job.value }
        #expect(when.duration(to: .now) < .seconds(2))
        #expect(mock.requests.count == 1)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["BELLYFLOP_TEST_KEYCHAIN"] == "1"))
    func keychainRoundTrip() throws {
        let endpoint = "https://\(UUID().uuidString.lowercased()).invalid/v1"
        defer { try? ModelKeychain.delete(kind: .openAI, baseURL: endpoint) }
        try ModelKeychain.save("fixture-only", kind: .openAI, baseURL: endpoint)
        #expect(try ModelKeychain.read(kind: .openAI, baseURL: endpoint + "/") == "fixture-only")
        #expect(try ModelKeychain.read(kind: .openAI, baseURL: endpoint + "/elsewhere") == nil)
        #expect(try ModelKeychain.read(kind: .anthropic, baseURL: endpoint) == nil)
        try ModelKeychain.save("updated", kind: .openAI, baseURL: endpoint)
        #expect(try ModelKeychain.read(kind: .openAI, baseURL: endpoint) == "updated")
        try ModelKeychain.delete(kind: .openAI, baseURL: endpoint)
        #expect(try ModelKeychain.read(kind: .openAI, baseURL: endpoint) == nil)
    }
}

@Test func removalUsesAnExactLocalTag() async throws {
    let mock = try await Fixture { _ in .init("") }
    let client = try ModelClient(kind: .ollama, baseURL: mock.root)
    try await client.remove(model: "example:2b")
    let request = try #require(mock.requests.first)
    #expect(request.hasPrefix("DELETE /api/delete "))
    #expect(request.contains(#""model":"example:2b""#))
    let remote = try ModelClient(kind: .openAI, baseURL: "https://example.invalid")
    await #expect(throws: ProviderError.localOnly) { try await remote.remove(model: "example:2b") }
}
