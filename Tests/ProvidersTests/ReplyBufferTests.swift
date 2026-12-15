import Foundation
import Testing

@testable import Providers

struct ReplyBufferTests {
    @Test func completePreservesSplitUTF8AndTrailingBytes() async throws {
        let head = #"{"choices":[{"finish_reason":"stop","message":{"content":""#
        let text = String(repeating: "x", count: 4095 - head.utf8.count) + "🐋 end"
        let mock = try await Fixture { _ in .init(head + text + #""}}]}"#) }
        let client = try ModelClient(kind: .openAI, baseURL: mock.root + "/v1")
        let reply = try await client.complete(model: "demo", system: "Answer", prompt: "Go")
        #expect(reply.text == text)
        #expect(mock.requests.count == 1)
    }

    // Exercise the decoded byte limit directly, independently of the header check.
    @Test(arguments: [4095, 4096, 4097, 8192, 8197])
    func decodedLimitCountsFullBlocksAndRemainder(_ limit: Int) async throws {
        let body = String(repeating: "z", count: limit)
        let mock = try await Fixture { request in
            if request.hasPrefix("GET /over ") { return .init(body + "!", stall: true) }
            return .init(body)
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.connectionProxyDictionary = [:]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let url = try #require(URL(string: mock.root))
        let (exact, _) = try await session.bytes(from: url)
        let data = try await Transport.readReply(exact, limit: limit)
        #expect(data == Data(body.utf8))
        let (over, _) = try await session.bytes(from: url.appendingPathComponent("over"))
        await #expect(throws: ProviderError.tooLarge) {
            try await Transport.readReply(over, limit: limit)
        }
        #expect(mock.requests.count == 2)
    }
}
