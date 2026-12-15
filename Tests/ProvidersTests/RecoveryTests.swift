import Foundation
import Testing

@testable import Providers

extension Fixture.Response {
    // Close after sending a partial body. The client has already received HTTP 200.
    fileprivate init(interrupted body: String) {
        let head = "HTTP/1.1 200 OK\r\nContent-Length: \(body.utf8.count + 1)\r\nConnection: close\r\n\r\n"
        bytes = Data((head + body).utf8)
        stall = false
    }
}

struct RecoveryTests {
    @Test func timeoutRecoveryDependsOnWhatWasSent() {
        let check = Transport.Query.modelCheck.failure(for: .timedOut).localizedDescription
        let reply = Transport.Query.generation.failure(for: .timedOut).localizedDescription
        #expect(check.contains("no prompt") && check.contains("Refresh"))
        #expect(reply.contains("before resending") && !reply.contains("no prompt"))
    }

    @Test(arguments: [URLError.Code.cannotConnectToHost, .cannotFindHost, .serverCertificateUntrusted])
    func unrelatedFailuresDoNotClaimTheConnectionDropped(_ code: URLError.Code) {
        #expect(Transport.Query.modelCheck.failure(for: code) == .unavailable)
        #expect(Transport.Query.generation.failure(for: code) == .unavailable)
    }

    @Test(arguments: ProviderKind.allCases)
    func droppedReplyDoesNotInviteImmediateResubmission(_ kind: ProviderKind) async throws {
        let mock = try await Fixture { request in
            if request.hasPrefix("POST /api/show ") { return .init(#"{"capabilities":["completion"]}"#) }
            return .init(interrupted: #"{"content":"private fragment""#)
        }
        let client = try ModelClient(kind: kind, baseURL: mock.root)
        do {
            _ = try await client.complete(model: "demo", system: "Answer", prompt: "private goal")
            Issue.record("Accepted a dropped reply")
        } catch let error as ProviderError {
            let message = error.localizedDescription
            #expect(message.contains("before resending"))
            #expect(!message.contains("private"))
        }
        #expect(mock.requests.count == (kind == .ollama ? 2 : 1))
    }

    @Test(arguments: [true, false])
    func droppedModelCheckStopsBeforeInference(_ list: Bool) async throws {
        let mock = try await Fixture { _ in .init(interrupted: #"{"models":["#) }
        let client = try ModelClient(kind: .ollama, baseURL: mock.root)
        do {
            if list {
                _ = try await client.models()
            } else {
                _ = try await client.complete(model: "demo", system: "Answer", prompt: "private goal")
            }
            Issue.record("Accepted a dropped model check")
        } catch let error as ProviderError {
            #expect(error.localizedDescription.contains("Refresh"))
        }
        #expect(mock.requests.count == 1)
        #expect(mock.requests.first?.contains("private goal") == false)
    }
}
