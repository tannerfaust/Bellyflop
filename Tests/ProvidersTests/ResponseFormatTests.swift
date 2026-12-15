import Foundation
import Testing

@testable import Providers

struct ResponseFormatTests {
    @Test func eventStreamFailsAtHeadersWithoutRetry() async throws {
        let mock = try await Fixture { _ in
            .init(
                "event: ping\ndata: private\n\n", stall: true,
                contentType: "Text/Event-Stream; charset=utf-8")
        }
        let client = try ModelClient(kind: .openAI, baseURL: mock.root + "/v1")
        let start = ContinuousClock.now
        do {
            _ = try await client.complete(model: "demo", system: "Answer", prompt: "Go")
            Issue.record("Accepted an event stream as a completed answer")
        } catch let error as ProviderError {
            #expect(error.localizedDescription.contains("non-streaming JSON"))
            #expect(!error.localizedDescription.contains("private"))
        }
        #expect(start.duration(to: .now) < .seconds(2))
        #expect(mock.requests.count == 1)
        #expect(mock.requests.first?.contains(#""stream":false"#) == true)
    }

    @Test func statusTakesPrecedenceOverFormat() async throws {
        let mock = try await Fixture { _ in
            .init("data: private\n\n", status: 429, contentType: "text/event-stream")
        }
        let client = try ModelClient(kind: .anthropic, baseURL: mock.root + "/v1")
        await #expect(throws: ProviderError.status(429)) {
            try await client.complete(model: "demo", system: "Answer", prompt: "Go")
        }
        #expect(mock.requests.count == 1)
    }
}
