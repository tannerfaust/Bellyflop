import Foundation
import Testing

@testable import Providers

struct ProviderCancellationTests {
    // Stop in the decoder itself so no scheduler delay or large response is required.
    private struct DecodingProbe: Decodable {
        init(from decoder: Decoder) throws {
            let value = try decoder.singleValueContainer()
            withUnsafeCurrentTask { $0?.cancel() }
            _ = try value.decode(Bool.self)
        }
    }

    @Test(arguments: [Transport.Query.modelCheck, .generation], ["true", "42"])
    func stopDuringDecodingWinsOverTheResult(_ query: Transport.Query, _ body: String) async throws {
        let mock = try await Fixture { _ in .init(body) }
        let endpoint = try Endpoint(kind: .ollama, baseURL: mock.root)
        let server = Transport(endpoint: endpoint, key: nil)
        let job = Task {
            let path = query == .modelCheck ? "api/show" : "api/chat"
            let request = try server.request(path, body: ["model": "demo"])
            let _: DecodingProbe = try await server.fetch(request, for: query)
        }
        await #expect(throws: CancellationError.self) { try await job.value }
        #expect(mock.requests.count == 1)
    }

    @Test func stopBeforeSerializationSkipsRequestConstruction() async throws {
        let client = try ModelClient(kind: .openAI, baseURL: "https://synthetic.invalid/v1")
        let job = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try client.chatRequest(
                model: "demo", system: "Answer", prompt: "Check", image: nil, json: true, maxTokens: 512)
        }
        await #expect(throws: CancellationError.self) { try await job.value }
    }
}
