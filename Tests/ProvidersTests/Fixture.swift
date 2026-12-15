import Foundation
import Network
import os

/// Tiny loopback-only fixture so URLSession handles redirects, framing and cancellation for real.
final class Fixture: Sendable {
    struct Response: Sendable {
        let bytes: Data
        let stall: Bool

        init(
            _ body: String, status: Int = 200, header: String = "", stall: Bool = false,
            contentType: String = "application/x-ndjson"
        ) {
            let length = body.utf8.count + (stall ? 1 : 0)
            let headers =
                "HTTP/1.1 \(status) Fixture\r\nContent-Length: \(length)\r\nConnection: close\r\nContent-Type: \(contentType)\r\n\(header)\r\n"
            bytes = Data((headers + body).utf8)
            self.stall = stall
        }
    }

    private let listener: NWListener
    private let queue = DispatchQueue(label: "Bellyflop.provider.fixture")
    private let history = OSAllocatedUnfairLock(initialState: [String]())
    private let handler: @Sendable (String) -> Response
    var requests: [String] { history.withLock { $0 } }
    var root: String { "http://127.0.0.1:\(listener.port!.rawValue)" }

    init(_ handler: @escaping @Sendable (String) -> Response) async throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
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
            receive(connection, accumulated: Data())
        }
        listener.start(queue: queue)
        for try await _ in ready.stream {}
    }

    deinit { listener.cancel() }

    private func receive(_ connection: NWConnection, accumulated: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) {
            [weak self] chunk, _, end, error in
            guard let self, let chunk, error == nil else {
                connection.cancel()
                return
            }
            let data = accumulated + chunk
            let request = String(decoding: data, as: UTF8.self)
            if let boundary = request.range(of: "\r\n\r\n") {
                let lengthHeader = request[..<boundary.lowerBound].components(separatedBy: "\r\n")
                    .first { $0.lowercased().hasPrefix("content-length: ") }
                let length = lengthHeader.flatMap { Int($0.dropFirst("content-length: ".count)) } ?? 0
                if request[boundary.upperBound...].utf8.count >= length {
                    history.withLock { $0.append(request) }
                    let response = handler(request)
                    connection.send(
                        content: response.bytes,
                        completion: .contentProcessed { _ in
                            if response.stall {
                                self.queue.asyncAfter(deadline: .now() + 4) { connection.cancel() }
                            } else {
                                connection.cancel()
                            }
                        })
                    return
                }
            }
            if end || data.count > 1_000_000 {
                connection.cancel()
                return
            }
            receive(connection, accumulated: data)
        }
    }
}
