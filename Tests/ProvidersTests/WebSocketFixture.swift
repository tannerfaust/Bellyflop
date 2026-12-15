import Foundation
import Network
import os

@testable import Providers

/// Real HTTP Upgrade and WebSocket framing over a random, loopback-only port. No API key,
/// external server, macOS permissions or third-party dependencies are needed.
final class WebSocketFixture: Sendable {
    static let ready = #"{"setupComplete":{}}"#

    private let listener: NWListener
    private let queue = DispatchQueue(label: "Bellyflop.live.fixture")
    private let history = OSAllocatedUnfairLock(initialState: [String]())
    private let handler: @Sendable (Int) -> [String]
    var requests: [String] { history.withLock { $0 } }

    init(_ handler: @escaping @Sendable (Int) -> [String]) async throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        let protocolOptions = NWProtocolWebSocket.Options()
        protocolOptions.autoReplyPing = true
        parameters.defaultProtocolStack.applicationProtocols.insert(protocolOptions, at: 0)
        listener = try NWListener(using: parameters)
        self.handler = handler
        let ready = AsyncThrowingStream<Void, Error>.makeStream()
        listener.stateUpdateHandler = { state in
            switch state {
            case .failed(let error), .waiting(let error): ready.continuation.finish(throwing: error)
            case .ready: ready.continuation.finish()
            default: break
            }
        }
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { return }
            connection.start(queue: queue)
            receive(connection)
        }
        listener.start(queue: queue)
        for try await _ in ready.stream {}
    }

    deinit { listener.cancel() }

    func client(timeout: Duration = .seconds(5)) -> GeminiLive {
        let request = URLRequest(url: URL(string: "ws://127.0.0.1:\(listener.port!.rawValue)/live")!)
        return GeminiLive(socket: Transport.webSocket(request), setupTimeout: timeout)
    }

    private func receive(_ connection: NWConnection) {
        connection.receiveMessage { [weak self] data, context, _, error in
            guard let self, let data, error == nil,
                let frame = context?.protocolMetadata(definition: NWProtocolWebSocket.definition)
                    as? NWProtocolWebSocket.Metadata, frame.opcode == .text
            else {
                connection.cancel()
                return
            }
            let index = history.withLock {
                $0.append(String(decoding: data, as: UTF8.self))
                return $0.count - 1
            }
            for (number, value) in handler(index).enumerated() {
                let type = NWProtocolWebSocket.Metadata(opcode: number.isMultiple(of: 2) ? .text : .binary)
                let frame = NWConnection.ContentContext(identifier: "reply", metadata: [type])
                connection.send(
                    content: Data(value.utf8), contentContext: frame, isComplete: true,
                    completion: .contentProcessed { error in
                        if error != nil { connection.cancel() }
                    })
            }
            receive(connection)
        }
    }
}
