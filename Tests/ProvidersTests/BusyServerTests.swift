import Foundation
import Testing

@testable import Providers

struct BusyServerTests {
    @Test(arguments: [429, 503])
    func busyReplyGivesTheWaitWithoutRetrying(_ status: Int) async throws {
        let server = try await Fixture { _ in
            .init("private error", status: status, header: "rEtRy-aFteR: 37\r\n")
        }
        let client = try ModelClient(kind: .openAI, baseURL: server.root)
        do {
            _ = try await client.complete(model: "demo", system: "", prompt: "private task")
            Issue.record("Accepted a busy response")
        } catch let error as ProviderError {
            let message = error.localizedDescription
            #expect(message.contains("37 seconds"))
            #expect(!message.contains("private"))
        }
        #expect(server.requests.count == 1)
    }

    @Test(arguments: [true, false])
    func gatewayTimeoutExplainsWhetherAPromptWasSent(_ check: Bool) async throws {
        let server = try await Fixture { request in
            if !check && request.hasPrefix("POST /api/show ") {
                return .init(#"{"capabilities":["completion"]}"#)
            }
            return .init("private error", status: 504, header: "Retry-After: 37\r\n")
        }
        let client = try ModelClient(kind: .ollama, baseURL: server.root)
        do {
            _ = try await client.complete(model: "demo", system: "", prompt: "private task")
            Issue.record("Accepted a gateway timeout")
        } catch let error as ProviderError {
            let message = error.localizedDescription
            #expect(message.contains("504"))
            #expect(message.contains("no prompt") == check)
            #expect(message.contains("before resending") != check)
            #expect(!message.contains("37"))
        }
        #expect(server.requests.count == (check ? 1 : 2))
        #expect(server.requests.last?.contains("private task") == !check)
    }

    @Test func overloadWithoutADelayDoesNotBlameMemory() throws {
        let server = URL(string: "https://api.anthropic.com/v1/messages")!
        let other = URL(string: "https://example.invalid/v1/chat/completions")!
        for (url, code) in [(server, 529), (other, 503), (other, 529)] {
            let response = try #require(
                HTTPURLResponse(url: url, statusCode: code, httpVersion: nil, headerFields: nil))
            let failure = Transport.Query.generation.failure(for: response)
            if url == other && code == 529 {
                #expect(failure == .status(529))
            } else {
                #expect(failure.localizedDescription.contains("later"))
                #expect(!failure.localizedDescription.contains("memory"))
            }
        }
    }

    @Test(arguments: ["-1", "+37", "0", "86401", "37.5", "37, 44", "37 private", "99999999999999999999"])
    func invalidOrExcessiveDelaysCannotChangeTheAdvice(_ value: String) throws {
        let response = try #require(
            HTTPURLResponse(
                url: URL(string: "https://example.invalid/v1/models")!, statusCode: 429, httpVersion: nil,
                headerFields: ["Retry-After": value]))
        #expect(Transport.Query.modelCheck.failure(for: response) == .status(429))
    }
}
