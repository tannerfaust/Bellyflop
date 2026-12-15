import Foundation

/// Google Live v1beta uses exactly one top-level message field per client frame.
/// https://aistudio.google.com/api-reference/live/bidi-generate-content
enum LiveWire {
    static let tool = "propose_step"

    static func checked(_ value: String) throws -> String {
        guard value.utf8.count <= 65_536 else { throw ProviderError.tooLarge }
        guard !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw LiveError.text }
        return value
    }

    static func message(_ object: [String: Any]) throws -> URLSessionWebSocketTask.Message {
        guard let bytes = try? JSONSerialization.data(withJSONObject: object, options: .withoutEscapingSlashes)
        else { throw LiveError.malformed }
        return .string(String(decoding: bytes, as: UTF8.self))
    }

    static func setup(system: String, proactiveVideo: Bool) throws -> URLSessionWebSocketTask.Message {
        // Gemini 4 Live defaults to non-blocking calls. Require a result before continuing.
        // Blocking works with the default (minimal) reasoning setting.
        let function: [String: Any] = [
            "name": tool,
            "behavior": "BLOCKING",
            "description": "Propose one step for local review. Wait for the result before proposing another.",
            "parameters": [
                "type": "OBJECT",
                "properties": [
                    "actionJSON": [
                        "type": "STRING",
                        "description": "One Bellyflop action object encoded as a JSON string.",
                    ]
                ],
                "required": ["actionJSON"],
            ] as [String: Any],
        ]
        var config: [String: Any] = [
            "model": "models/" + GeminiLive.model,
            "generationConfig": ["responseModalities": ["AUDIO"]],
            "systemInstruction": ["parts": [["text": try checked(system)]]],
            "tools": [["functionDeclarations": [function]]],
            "inputAudioTranscription": [:] as [String: Any],
            "outputAudioTranscription": [:] as [String: Any],
            "contextWindowCompression": ["slidingWindow": [:] as [String: Any]],
        ]
        if proactiveVideo {
            config["proactivity"] = ["proactiveAudio": true, "proactiveVideo": true]
        }
        return try message(["setup": config])
    }

    static func media(_ kind: String, data: Data, mime: String) throws -> URLSessionWebSocketTask.Message {
        try message(["realtimeInput": [kind: ["mimeType": mime, "data": data.base64EncodedString()]]])
    }

    static func response(id: String, result: String) throws -> URLSessionWebSocketTask.Message {
        let reply: [String: Any] = ["id": id, "name": tool, "response": ["result": try checked(result)]]
        return try message(["toolResponse": ["functionResponses": [reply]]])
    }
}

/// A single serverContent message can hold transcript fragments, multiple PCM chunks
/// and a turn boundary. Preserve whitespace and process every part.
struct LiveFrame: Decodable {
    struct Notice: Decodable {
        // Enforce an object even for setupComplete, where all fields can be absent.
        let timeLeft: String?
    }
    private struct Call: Decodable {
        struct Function: Decodable {
            let id, name: String
            let args: [String: String]
        }
        let functionCalls: [Function]
    }
    private struct Cancellation: Decodable { let ids: [String] }
    private struct Content: Decodable {
        struct Transcript: Decodable { let text: String? }
        struct Turn: Decodable {
            struct Part: Decodable {
                struct Blob: Decodable {
                    let mimeType: String
                    let data: Data
                }
                let inlineData: Blob?
                let thought: Bool?
            }
            let parts: [Part]?
        }
        let interrupted, turnComplete: Bool?
        let inputTranscription, outputTranscription: Transcript?
        let modelTurn: Turn?
    }
    private struct Failure: Decodable { let code: Int? }

    let setupComplete: Notice?
    private let serverContent: Content?
    private let toolCall: Call?
    private let toolCallCancellation: Cancellation?
    private let goAway: Notice?
    private let error: Failure?

    static func decode(_ message: URLSessionWebSocketTask.Message) throws -> Self {
        let data: Data
        switch message {
        case .string(let value): data = Data(value.utf8)
        case .data(let bytes): data = bytes
        @unknown default: throw LiveError.malformed
        }
        guard let frame = try? JSONDecoder().decode(Self.self, from: data) else { throw LiveError.malformed }
        if let error = frame.error {
            if let code = error.code, (400...599).contains(code) { throw ProviderError.status(code) }
            throw LiveError.disconnected
        }
        if frame.goAway != nil { throw LiveError.expiring }
        let fields = [
            frame.setupComplete != nil, frame.serverContent != nil, frame.toolCall != nil,
            frame.toolCallCancellation != nil,
        ]
        guard fields.filter({ $0 }).count <= 1 else { throw LiveError.malformed }
        return frame
    }

    func events() throws -> [GeminiLive.Event] {
        if setupComplete != nil { throw LiveError.malformed }
        if let toolCall {
            guard toolCall.functionCalls.count == 1, let call = toolCall.functionCalls.first,
                call.name == LiveWire.tool, Self.validID(call.id),
                call.args.count == 1, let action = call.args["actionJSON"],
                !action.isEmpty, action.utf8.count <= 65_536
            else { throw LiveError.proposal }
            return [.proposal(id: call.id, actionJSON: action)]
        }
        if let cancellation = toolCallCancellation {
            guard (1...1024).contains(cancellation.ids.count), cancellation.ids.allSatisfy(Self.validID)
            else { throw LiveError.malformed }
            return [.cancelled(ids: cancellation.ids)]
        }
        guard let content = serverContent else { return [] }  // Usage or voice activity metadata.
        var events: [GeminiLive.Event] = []
        if let text = content.inputTranscription?.text, !text.isEmpty {
            let closing = content.interrupted == true || content.turnComplete == true
            events.append(closing ? .closingTranscript(text) : .inputTranscript(text))
        }
        if let text = content.outputTranscription?.text, !text.isEmpty {
            events.append(.outputTranscript(text))
        }
        if content.interrupted == true {
            events.append(.interrupted)
        } else {
            for part in content.modelTurn?.parts ?? [] where part.thought != true {
                guard let blob = part.inlineData, !blob.data.isEmpty else { continue }
                let mime = blob.mimeType.lowercased().replacingOccurrences(of: " ", with: "")
                guard ["audio/pcm;rate=24000", "audio/pcm"].contains(mime), blob.data.count.isMultiple(of: 2)
                else { throw LiveError.malformed }
                events.append(.audio(blob.data))
            }
        }
        if content.turnComplete == true { events.append(.turnComplete) }
        return events
    }

    private static func validID(_ value: String) -> Bool {
        (1...256).contains(value.utf8.count) && value.utf8.allSatisfy { (33...126).contains($0) }
    }
}
