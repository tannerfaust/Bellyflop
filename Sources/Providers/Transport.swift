import Foundation

/// Never forward requests (including images or authentication) to Location headers.
private final class RefuseRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

struct Transport: Sendable {
    let endpoint: Endpoint
    let key: String?

    private static let local = session(local: true)
    private static let remote = session(local: false)
    private static let downloads = session(local: true, lifetime: 6 * 3600)
    private static let live = session(local: false, lifetime: 3600)

    /// WebSocket upgrades use the same redirect refusal and cache policy as HTTP.
    static func webSocket(_ request: URLRequest) -> URLSessionWebSocketTask {
        live.webSocketTask(with: request)
    }

    private static func session(local: Bool, lifetime: TimeInterval = 150) -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForResource = lifetime
        if local { configuration.connectionProxyDictionary = [:] }
        return URLSession(configuration: configuration, delegate: RefuseRedirects(), delegateQueue: nil)
    }

    func request(_ path: String, body: [String: Any]? = nil) throws -> URLRequest {
        try Task.checkCancellation()
        var url = endpoint.base.appendingPathComponent(path)
        if endpoint.kind == .anthropic && path == "models" {
            url = url.appending(queryItems: [URLQueryItem(name: "limit", value: "1000")])
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = body == nil ? 15 : 120
        request.setValue(
            path == "api/pull" ? "application/x-ndjson" : "application/json", forHTTPHeaderField: "Accept")
        if endpoint.kind == .anthropic {
            request.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
        }
        if let key {
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        } else if ["api.openai.com", "api.anthropic.com"].contains(endpoint.base.host) {
            throw ProviderError.key
        }
        if let body {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            guard JSONSerialization.isValidJSONObject(body),
                let data = try? JSONSerialization.data(withJSONObject: body, options: .withoutEscapingSlashes)
            else { throw ProviderError.malformed }
            guard data.count <= 8 * 1024 * 1024 else { throw ProviderError.tooLarge }
            request.httpBody = data
        }
        return request
    }

    // Both a native model check and a generation use POST. Only the latter sends a prompt.
    enum Query {
        case modelCheck, generation

        func failure(for response: HTTPURLResponse) -> ProviderError {
            let code = response.statusCode
            if code == 504 {
                return self == .modelCheck ? .modelCheckGatewayTimeout : .replyGatewayTimeout
            }
            let overloaded = code == 529 && response.url?.host == "api.anthropic.com"
            guard code == 429 || code == 503 || overloaded else { return .status(code) }
            // Show a bounded delay only. Never reflect header text or replay a request.
            if let value = response.value(forHTTPHeaderField: "Retry-After"),
                value.utf8.count <= 5, value.utf8.allSatisfy({ (48...57).contains($0) }),
                let seconds = Int(value), (1...86_400).contains(seconds)
            {
                return .busy(code, seconds: seconds)
            }
            return code == 429 ? .status(code) : .busy(code, seconds: nil)
        }

        func failure(for code: URLError.Code) -> ProviderError {
            switch (self, code) {
            case (.modelCheck, .timedOut): .modelCheckTimedOut
            case (.modelCheck, .networkConnectionLost): .modelCheckInterrupted
            case (.generation, .timedOut): .replyTimedOut
            case (.generation, .networkConnectionLost): .replyInterrupted
            default: .unavailable
            }
        }
    }

    func fetch<T: Decodable>(_ request: URLRequest, for query: Query) async throws -> T {
        let data = try await transfer(request, query: query)
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        // Stop can arrive after the transport finishes, while the decoder is still working.
        let decoded = try? decoder.decode(T.self, from: data)
        try Task.checkCancellation()
        guard let result = decoded else { throw ProviderError.malformed }
        return result
    }

    func download(
        _ request: URLRequest, progress: @escaping @Sendable (PullProgress) -> Void
    ) async throws {
        _ = try await transfer(request, progress: progress)
    }

    func send(_ request: URLRequest) async throws {
        _ = try await transfer(request)
    }

    private func transfer(
        _ request: URLRequest, query: Query? = nil, progress: (@Sendable (PullProgress) -> Void)? = nil
    ) async throws -> Data {
        try Task.checkCancellation()
        let session = progress != nil ? Self.downloads : (endpoint.isLoopback ? Self.local : Self.remote)
        do {
            let (bytes, response) = try await session.bytes(for: request)
            let task = bytes.task
            defer { task.cancel() }
            guard let http = response as? HTTPURLResponse else { throw ProviderError.malformed }
            guard (200..<300).contains(http.statusCode) else {
                throw query?.failure(for: http) ?? ProviderError.status(http.statusCode)
            }
            // An event stream can keep the JSON reader waiting for a document that never arrives.
            if query != nil, http.mimeType?.lowercased() == "text/event-stream" {
                throw ProviderError.unexpectedStream
            }
            let limit = progress == nil ? 2 * 1024 * 1024 : 64 * 1024
            if progress == nil, response.expectedContentLength > limit { throw ProviderError.tooLarge }
            return try await withTaskCancellationHandler {
                guard let progress else { return try await Self.readReply(bytes, limit: limit) }
                // A model pull carries per-layer progress in NDJSON, never the weights themselves.
                var buffer = Data()
                for try await byte in bytes {
                    if byte == 10 {
                        if !buffer.isEmpty {
                            try Task.checkCancellation()
                            if try PullProgress.emit(buffer, to: progress) { return Data() }
                            buffer.removeAll(keepingCapacity: true)
                        }
                    } else {
                        guard buffer.count < limit else { throw ProviderError.tooLarge }
                        buffer.append(byte)
                    }
                }
                try Task.checkCancellation()
                guard !buffer.isEmpty, try PullProgress.emit(buffer, to: progress)
                else { throw ProviderError.pullFailed }
                return Data()
            } onCancel: {
                task.cancel()
            }
        } catch {
            if Task.isCancelled || (error as? URLError)?.code == .cancelled { throw CancellationError() }
            if let failure = error as? ProviderError { throw failure }
            if let code = (error as? URLError)?.code {
                if let query { throw query.failure(for: code) }
                if code == .timedOut { throw ProviderError.timedOut }
            }
            throw ProviderError.unavailable
        }
    }

    // Batch Data writes and check Stop even when AsyncBytes can drain without suspending.
    // Count decoded bytes independently of Content-Length for chunked and compressed replies.
    static func readReply(_ bytes: URLSession.AsyncBytes, limit: Int) async throws -> Data {
        let blockSize = 4096
        var block = [UInt8]()
        block.reserveCapacity(blockSize)
        var reply = Data()
        for try await byte in bytes {
            guard reply.count + block.count < limit else { throw ProviderError.tooLarge }
            block.append(byte)
            if block.count == blockSize {
                try Task.checkCancellation()
                reply.append(contentsOf: block)
                block.removeAll(keepingCapacity: true)
            }
        }
        try Task.checkCancellation()
        reply.append(contentsOf: block)
        return reply
    }
}

/// Progress refers to the current layer. The total model size is unknown until Ollama resolves it.
public struct PullProgress: Sendable, Equatable {
    public let status: String
    public let fraction: Double?

    private struct Update: Decodable {
        let status, error: String?
        let completed, total: Int64?
    }

    fileprivate static func emit(_ data: Data, to callback: (Self) -> Void) throws -> Bool {
        guard let update = try? JSONDecoder().decode(Update.self, from: data),
            update.error == nil, let status = update.status, !status.isEmpty
        else { throw ProviderError.pullFailed }
        // A remote string can contain server paths or reflected input. Display known states only.
        if status == "success" {
            callback(Self(status: "Installed", fraction: 1))
            return true
        }
        let description: String
        switch status {
        case "pulling manifest": description = "Reading manifest"
        case "verifying sha256 digest": description = "Verifying download"
        case "writing manifest", "removing any unused layers": description = "Finishing installation"
        default: description = "Downloading layer"
        }
        var fraction: Double?
        if let total = update.total, total > 0 {
            fraction = min(1, max(0, Double(update.completed ?? 0) / Double(total)))
        }
        callback(Self(status: description, fraction: fraction))
        return false
    }
}
