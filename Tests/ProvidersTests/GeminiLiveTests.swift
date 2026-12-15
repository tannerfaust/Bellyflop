import CoreGraphics
import Foundation
import ImageIO
import Security
import Testing

@testable import Providers

@Suite(.timeLimit(.minutes(1)))
struct GeminiLiveTests {
    private static let proposal =
        #"{"toolCall":{"functionCalls":[{"id":"one","name":"propose_step","args":{"actionJSON":"{\"type\":\"scroll\"}"}}]}}"#

    @Test func closingSpeechCannotReleaseAPendingProposal() throws {
        let boundary = try LiveFrame.decode(
            .string(
                #"{"serverContent":{"inputTranscription":{"text":"A"},"turnComplete":true}}"#))
        let interrupted = try LiveFrame.decode(
            .string(
                #"{"serverContent":{"inputTranscription":{"text":"B"},"interrupted":true,"turnComplete":true}}"#
            ))
        #expect(try boundary.events() == [.closingTranscript("A"), .turnComplete])
        #expect(try interrupted.events() == [.closingTranscript("B"), .interrupted, .turnComplete])
    }

    private func object(_ string: String) throws -> [String: Any] {
        try #require(JSONSerialization.jsonObject(with: Data(string.utf8)) as? [String: Any])
    }

    private func jpeg(gray: CGFloat) throws -> Data {
        let context = try #require(
            CGContext(
                data: nil, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 16,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
        context.setFillColor(gray: gray, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 16, height: 16))
        let image = try #require(context.makeImage())
        let bytes = NSMutableData()
        let destination = try #require(
            CGImageDestinationCreateWithData(bytes, "public.jpeg" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        try #require(CGImageDestinationFinalize(destination))
        return bytes as Data
    }

    @Test func fixedOriginAndHeaderCredential() throws {
        let request = try GeminiLive.request(key: "  fixture-key\n")
        #expect(
            request.url?.absoluteString
                == "wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent"
        )
        #expect(request.value(forHTTPHeaderField: "x-goog-api-key") == "fixture-key")
        #expect(request.url?.query == nil)
        #expect(throws: ProviderError.key) { try GeminiLive(key: "fixture\nInvalid: bad") }
        #expect(throws: ProviderError.key) { try GeminiLive(key: "") }
        #expect(!String(reflecting: try GeminiLive(key: "fixture-key")).contains("fixture-key"))
    }

    @Test func googleCredentialScopeIsDistinctAndLocal() throws {
        // Check identity without querying or updating anyone’s Keychain.
        let google = GeminiLiveKeychain.credential.query
        let other = try ModelKeychain.credential(.openAI, "https://generativelanguage.googleapis.com/v1").query
        #expect(google[kSecAttrService] as? String == "app.bellyflop.models.geminiLive")
        #expect(other[kSecAttrService] as? String == "app.bellyflop.models.openAI")
        #expect(google[kSecAttrAccount] as? String != other[kSecAttrAccount] as? String)
        #expect(google[kSecAttrSynchronizable] as? Bool == false)
        #expect(google[kSecValueData] == nil)
    }

    @Test func bidirectionalAudioVideoTextAndProposal() async throws {
        let fixture = try await WebSocketFixture { index in
            switch index {
            case 0: [WebSocketFixture.ready]
            case 5:
                [
                    #"{"serverContent":{"inputTranscription":{"text":"Scroll "},"outputTranscription":{"text":"Okay. "},"modelTurn":{"parts":[{"inlineData":{"mimeType":"audio/pcm;rate=24000","data":"AAE="}},{"inlineData":{"mimeType":"audio/pcm;rate=24000","data":"AgM="}}]}}}"#,
                    Self.proposal,
                ]
            case 6: [#"{"serverContent":{"outputTranscription":{"text":"Done."},"turnComplete":true}}"#]
            default: []
            }
        }
        let live = fixture.client()
        let stream = try await live.start(system: "Use a single action.")
        var events = stream.makeAsyncIterator()
        try await live.sendPCM16(Data([1, 2, 3, 4]))
        let frame = try jpeg(gray: 0.5)
        try await live.sendJPEG(frame)
        try await live.sendText("Scroll down.")
        try await live.sendPCM16(Data([5, 6]))
        try await live.endAudio()
        #expect(try await events.next() == .inputTranscript("Scroll "))
        #expect(try await events.next() == .outputTranscript("Okay. "))
        #expect(try await events.next() == .audio(Data([0, 1])))
        #expect(try await events.next() == .audio(Data([2, 3])))
        #expect(try await events.next() == .proposal(id: "one", actionJSON: #"{"type":"scroll"}"#))
        await #expect(throws: LiveError.stale) { try await live.respond(id: "other", result: "wrong call") }
        try await live.respond(id: "one", result: "Reviewed.")
        await #expect(throws: LiveError.stale) { try await live.respond(id: "one", result: "repeat") }
        #expect(try await events.next() == .outputTranscript("Done."))
        #expect(try await events.next() == .turnComplete)
        await live.stop()
        await live.stop()
        #expect(try await events.next() == nil)
        await #expect(throws: LiveError.session) { try await live.sendText("After stop") }
        await #expect(throws: LiveError.session) { try await live.start(system: "No automatic resume.") }

        let messages = try fixture.requests.map(object)
        try #require(messages.count == 7)
        #expect(messages.allSatisfy { $0.count == 1 })
        let setup = try #require(messages[0]["setup"] as? [String: Any])
        #expect(setup["model"] as? String == "models/gemini-4-live")
        #expect(setup["proactivity"] == nil)
        let generation = try #require(setup["generationConfig"] as? [String: Any])
        #expect(generation["responseModalities"] as? [String] == ["AUDIO"])
        #expect(setup["inputAudioTranscription"] != nil && setup["outputAudioTranscription"] != nil)
        let instruction = try #require(setup["systemInstruction"] as? [String: [[String: String]]])
        #expect(instruction["parts"]?.first?["text"] == "Use a single action.")
        let tools = try #require(setup["tools"] as? [[String: [[String: Any]]]])
        let tool = try #require(tools.first?["functionDeclarations"]?.first)
        #expect(tool["name"] as? String == "propose_step")
        #expect(tool["behavior"] as? String == "BLOCKING")
        let parameters = try #require(tool["parameters"] as? [String: Any])
        #expect(parameters["required"] as? [String] == ["actionJSON"])
        let inputs = try messages[1...5].map { try #require($0["realtimeInput"] as? [String: Any]) }
        #expect(inputs.allSatisfy { $0.count == 1 })
        #expect(
            inputs[0]["audio"] as? [String: String] == ["mimeType": "audio/pcm;rate=16000", "data": "AQIDBA=="])
        #expect(
            inputs[1]["video"] as? [String: String] == [
                "mimeType": "image/jpeg", "data": frame.base64EncodedString(),
            ])
        #expect(inputs[2]["text"] as? String == "Scroll down.")
        #expect(
            inputs[3]["audio"] as? [String: String] == ["mimeType": "audio/pcm;rate=16000", "data": "BQY="])
        #expect(inputs[4]["audioStreamEnd"] as? Bool == true)
        let toolResponse = try #require(messages[6]["toolResponse"] as? [String: [[String: Any]]])
        let response = try #require(toolResponse["functionResponses"]?.first)
        #expect(response["id"] as? String == "one")
        #expect(response["name"] as? String == "propose_step")
        #expect(response["response"] as? [String: String] == ["result": "Reviewed."])
    }

    @Test func continuousInterleavedCaptureAndOptionalProactiveVideo() async throws {
        let fixture = try await WebSocketFixture { index in
            switch index {
            case 0: [WebSocketFixture.ready]
            case 11: [#"{"serverContent":{"inputTranscription":{"text":"First"}}}"#]
            case 60: [#"{"serverContent":{"inputTranscription":{"text":" second"}}}"#]
            case 83: [#"{"serverContent":{"turnComplete":true}}"#]
            default: []
            }
        }
        let live = fixture.client()
        let stream = try await live.start(system: "Describe changes.", proactiveVideo: true)
        var events = stream.makeAsyncIterator()
        // Simulate two seconds at 1 fps and 25 ms per audio chunk without sleeping.
        let frames = try [jpeg(gray: 0), jpeg(gray: 1)]
        for (second, frame) in frames.enumerated() {
            try await live.sendJPEG(frame)
            for chunk in 0..<40 {
                try await live.sendPCM16(Data(repeating: UInt8(second * 40 + chunk), count: 800))
            }
        }
        try await live.endAudio()
        #expect(try await events.next() == .inputTranscript("First"))
        #expect(try await events.next() == .inputTranscript(" second"))
        #expect(try await events.next() == .turnComplete)
        await live.stop()
        let messages = try fixture.requests.map(object)
        try #require(messages.count == 84)
        let setup = try #require(messages[0]["setup"] as? [String: Any])
        #expect(setup["proactivity"] as? [String: Bool] == ["proactiveAudio": true, "proactiveVideo": true])
        let inputs = messages.compactMap { $0["realtimeInput"] as? [String: Any] }
        let video = inputs.compactMap { ($0["video"] as? [String: String])?["data"] }
        #expect(video == frames.map { $0.base64EncodedString() })
        let chunks = inputs.compactMap { ($0["audio"] as? [String: String])?["data"] }
        #expect(chunks == (0..<80).map { Data(repeating: UInt8($0), count: 800).base64EncodedString() })
    }

    @Test func cancellationAndInterruptionInvalidatePendingCalls() async throws {
        let fixture = try await WebSocketFixture { index in
            switch index {
            case 0: [WebSocketFixture.ready, Self.proposal, #"{"toolCallCancellation":{"ids":["one"]}}"#]
            case 1:
                [
                    Self.proposal.replacingOccurrences(of: "one", with: "two"),
                    #"{"serverContent":{"interrupted":true,"turnComplete":true,"modelTurn":{"parts":[{"inlineData":{"mimeType":"audio/pcm","data":"AAE="}}]}}}"#,
                ]
            default: []
            }
        }
        let live = fixture.client()
        var events = try await live.start(system: "Wait for review.").makeAsyncIterator()
        #expect(try await events.next() == .proposal(id: "one", actionJSON: #"{"type":"scroll"}"#))
        #expect(try await events.next() == .cancelled(ids: ["one"]))
        try await live.respond(id: "one", result: "Approved")
        try await live.sendText("Second request")
        #expect(try await events.next() == .proposal(id: "two", actionJSON: #"{"type":"scroll"}"#))
        #expect(try await events.next() == .interrupted)
        #expect(try await events.next() == .turnComplete)
        try await live.respond(id: "two", result: "Approved")
        await live.stop()
        #expect(fixture.requests.count == 2)
    }

    @Test func delayedResultsCannotDisplaceAFreshCall() async throws {
        let fixture = try await WebSocketFixture { index in
            switch index {
            case 0: [WebSocketFixture.ready]
            case 1:
                [
                    #"{"toolCall":{"functionCalls":[{"id":"one","name":"propose_step","args":{"actionJSON":"{\"action\":\"scroll\",\"amount\":540}"}}]}}"#,
                    #"{"serverContent":{"inputTranscription":{"text":"Scroll down"}}}"#,
                    #"{"toolCallCancellation":{"ids":["one"]}}"#,
                ]
            case 2:
                [
                    #"{"toolCall":{"functionCalls":[{"id":"two","name":"propose_step","args":{"actionJSON":"{\"action\":\"scroll\",\"amount\":-540}"}}]}}"#,
                    #"{"serverContent":{"inputTranscription":{"text":"Wait"},"interrupted":true,"turnComplete":true}}"#,
                ]
            case 3:
                [
                    #"{"toolCall":{"functionCalls":[{"id":"fresh","name":"propose_step","args":{"actionJSON":"{\"action\":\"clear\"}"}}]}}"#,
                    #"{"toolCallCancellation":{"ids":["one"]}}"#,
                ]
            case 4: [#"{"serverContent":{"outputTranscription":{"text":"Received"},"turnComplete":true}}"#]
            case 5: [#"{"serverContent":{"outputTranscription":{"text":"Still here"},"turnComplete":true}}"#]
            default: []
            }
        }
        let live = fixture.client()
        var events = try await live.start(system: "Wait for review.").makeAsyncIterator()
        try await live.sendPCM16(Data([1, 2]))
        #expect(
            try await events.next() == .proposal(id: "one", actionJSON: #"{"action":"scroll","amount":540}"#))
        #expect(try await events.next() == .inputTranscript("Scroll down"))
        #expect(try await events.next() == .cancelled(ids: ["one"]))
        try await live.sendPCM16(Data([3, 4]))
        #expect(
            try await events.next() == .proposal(id: "two", actionJSON: #"{"action":"scroll","amount":-540}"#))
        #expect(try await events.next() == .closingTranscript("Wait"))
        #expect(try await events.next() == .interrupted)
        #expect(try await events.next() == .turnComplete)

        try await live.sendText("Clear instead")
        #expect(try await events.next() == .proposal(id: "fresh", actionJSON: #"{"action":"clear"}"#))
        #expect(try await events.next() == .cancelled(ids: ["one"]))
        // Both reviews finish late, while a different blocking call owns the response slot.
        try await live.respond(id: "one", result: "Cancelled review")
        try await live.respond(id: "two", result: "Interrupted review")
        try await live.respond(id: "fresh", result: "Cleared")
        await #expect(throws: LiveError.stale) { try await live.respond(id: "fresh", result: "Duplicate") }
        #expect(try await events.next() == .outputTranscript("Received"))
        #expect(try await events.next() == .turnComplete)

        // Wait for the peer to read past every result before inspecting its history.
        try await live.sendText("Continue")
        #expect(try await events.next() == .outputTranscript("Still here"))
        #expect(try await events.next() == .turnComplete)
        await live.stop()
        #expect(try await events.next() == nil)

        let messages = try fixture.requests.map(object)
        try #require(messages.count == 6)
        #expect(messages.compactMap { $0["setup"] }.count == 1)
        #expect(messages[3]["realtimeInput"] as? [String: String] == ["text": "Clear instead"])
        #expect(messages.compactMap { $0["toolResponse"] }.count == 1)
        let tool = try #require(messages[4]["toolResponse"] as? [String: [[String: Any]]])
        let responses = try #require(tool["functionResponses"])
        try #require(responses.count == 1)
        #expect(responses[0]["id"] as? String == "fresh")
        #expect(responses[0]["name"] as? String == "propose_step")
        #expect(responses[0]["response"] as? [String: String] == ["result": "Cleared"])
        #expect(messages[5]["realtimeInput"] as? [String: String] == ["text": "Continue"])
    }
}

extension GeminiLiveTests {
    @Test func upgradeRefusesCrossOriginRedirects() async throws {
        let other = try await Fixture { _ in .init("not a websocket") }
        let redirect = try await Fixture { _ in
            .init("", status: 307, header: "Location: \(other.root)/different\r\n")
        }
        var request = try GeminiLive.request(key: "fixture-key")
        request.url = URL(string: redirect.root.replacingOccurrences(of: "http:", with: "ws:") + "/live")
        let live = GeminiLive(socket: Transport.webSocket(request), setupTimeout: .seconds(3))
        do {
            _ = try await live.start(system: "Private example")
            Issue.record("Accepted a redirect")
        } catch {
            #expect(!error.localizedDescription.contains("fixture-key"))
            #expect(!error.localizedDescription.contains("Private example"))
        }
        #expect(redirect.requests.count == 1)
        #expect(redirect.requests.first?.lowercased().contains("x-goog-api-key: fixture-key") == true)
        #expect(other.requests.isEmpty)
        await live.stop()
    }

    @Test func setupRequiresAcknowledgementAndHidesErrorBody() async throws {
        let fixture = try await WebSocketFixture { _ in
            [#"{"error":{"code":403,"message":"Reflected fixture-key or private prompt"}}"#]
        }
        let live = fixture.client()
        await #expect(throws: LiveError.session) { try await live.sendPCM16(Data([0, 0])) }
        do {
            _ = try await live.start(system: "Development only")
            Issue.record("Accepted a failed setup")
        } catch {
            #expect(error as? ProviderError == .status(403))
            #expect(!error.localizedDescription.contains("fixture-key"))
            #expect(!error.localizedDescription.contains("private prompt"))
        }
        await #expect(throws: LiveError.session) { try await live.sendJPEG(Data([0xff, 0xd8, 0xff, 0xd9])) }
        #expect(fixture.requests.count == 1)
    }

    @Test func setupDeadlineAndCancellation() async throws {
        let stalled = try await WebSocketFixture { _ in [] }
        let timed = stalled.client(timeout: .milliseconds(250))
        await #expect(throws: ProviderError.timedOut) { try await timed.start(system: "Waiting") }

        let waiting = try await WebSocketFixture { _ in [] }
        let live = waiting.client()
        let connecting = Task { try await live.start(system: "Waiting") }
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        while waiting.requests.isEmpty && .now < deadline { try await Task.sleep(for: .milliseconds(5)) }
        try #require(waiting.requests.count == 1)
        await #expect(throws: LiveError.session) { try await live.sendText("Before acknowledgement") }
        connecting.cancel()
        await #expect(throws: CancellationError.self) { try await connecting.value }
        #expect(waiting.requests.count == 1)
        await live.stop()
    }

    @Test func invalidMediaAndGuidanceStayLocal() async throws {
        let fixture = try await WebSocketFixture { _ in [WebSocketFixture.ready] }
        let live = fixture.client()
        let stream = try await live.start(system: "Audio checks")
        await #expect(throws: LiveError.audio) { try await live.sendPCM16(Data([1])) }
        await #expect(throws: LiveError.audio) { try await live.sendPCM16(Data()) }
        await #expect(throws: ProviderError.tooLarge) { try await live.sendPCM16(Data(count: 64_002)) }
        await #expect(throws: LiveError.image) { try await live.sendJPEG(Data([0xff, 0xd8, 1])) }
        await #expect(throws: LiveError.text) { try await live.sendText("  ") }
        await #expect(throws: ProviderError.tooLarge) {
            try await live.sendText(String(repeating: "x", count: 65_537))
        }
        await live.stop()
        var events = stream.makeAsyncIterator()
        #expect(try await events.next() == nil)
        #expect(fixture.requests.count == 1)
    }

    @Test func duplicateCallsAndExpiryCloseSession() async throws {
        let duplicate = try await WebSocketFixture { index in
            index == 0 ? [WebSocketFixture.ready, Self.proposal] : [Self.proposal]
        }
        let live = duplicate.client()
        var events = try await live.start(system: "Review.").makeAsyncIterator()
        #expect(try await events.next() == .proposal(id: "one", actionJSON: #"{"type":"scroll"}"#))
        try await live.respond(id: "one", result: "Reviewed")
        do {
            _ = try await events.next()
            Issue.record("Accepted duplicate proposal")
        } catch { #expect(error as? LiveError == .proposal) }
        await #expect(throws: LiveError.session) { try await live.sendText("After duplicate") }
        #expect(duplicate.requests.count == 2)

        let expiring = try await WebSocketFixture { _ in
            [WebSocketFixture.ready, #"{"goAway":{"timeLeft":"10s"}}"#]
        }
        let expired = expiring.client()
        var closing = try await expired.start(system: "Stop on expiry").makeAsyncIterator()
        do {
            _ = try await closing.next()
            Issue.record("Missing expiry notice")
        } catch { #expect(error as? LiveError == .expiring) }
        await #expect(throws: LiveError.session) { try await expired.sendText("After expiry") }
        #expect(expiring.requests.count == 1)
    }

    @Test(arguments: [
        #"{"toolCall":{"functionCalls":[{"name":"unexpected","id":"one","args":{"actionJSON":"{}"}}]}}"#,
        #"{"toolCall":{"functionCalls":[{"name":"propose_step","id":"one","args":{"actionJSON":"{}","extra":"x"}}]}}"#,
        #"{"toolCall":{"functionCalls":[{"name":"propose_step","id":"one","args":{"actionJSON":{}}}]}}"#,
        #"{"toolCall":{"functionCalls":[{"name":"propose_step","id":"one","args":{"actionJSON":"{}"}},{"name":"propose_step","id":"two","args":{"actionJSON":"{}"}}]}}"#,
        #"{"toolCallCancellation":{"ids":[]}}"#,
        #"{"setupComplete":{},"serverContent":{"turnComplete":true}}"#,
        #"{"serverContent":{"modelTurn":{"parts":[{"inlineData":{"mimeType":"audio/pcm;rate=24000","data":"AA=="}}]}}}"#,
        #"{"serverContent":{"modelTurn":{"parts":[{"inlineData":{"mimeType":"audio/pcm;rate=8000","data":"AAE="}}]}}}"#,
    ])
    func malformedFramesNeverBecomeActionsOrAudio(_ raw: String) {
        #expect(throws: LiveError.self) { try LiveFrame.decode(.string(raw)).events() }
    }
}
