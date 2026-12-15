import Foundation
import Testing

@testable import Voice

@Suite("Whisper correction")
struct WhisperDeliveryTests {
    private let queue = DispatchQueue(label: "WhisperDeliveryTests")

    private func audio(_ frames: Int, voiced: Bool) -> [Int16] {
        let amplitude: Int16 = voiced ? 2000 : 0
        return (0..<(WhisperSegmenter.frameSize * frames)).map {
            ($0 / 32).isMultiple(of: 2) ? amplitude : -amplitude
        }
    }

    @Test func correctionCanReplaceAFinalBeforeOnset() async throws {
        let delivery = WhisperDelivery(queue: queue, isStopPhrase: { _ in false })
        let (events, sink) = AsyncStream.makeStream(of: VoiceEvent.self)
        try queue.sync {
            var detector = WhisperSegmenter()
            _ = try detector.append(audio(12, voiced: true) + audio(36, voiced: false))
            #expect(!detector.possibleOnset)
            #expect(try detector.append(audio(5, voiced: true)).isEmpty)
            #expect(detector.possibleOnset)
            delivery.send(.final("Open Atlas"), possibleOnset: detector.possibleOnset, to: sink)
            #expect(try detector.append(audio(1, voiced: true)) == [.speechBegan])
            delivery.cancel()
            sink.finish()
        }
        var iterator = events.makeAsyncIterator()
        #expect(await iterator.next() == nil)
    }

    @Test func stalledAudioStillResolvesOnce() async {
        let delivery = WhisperDelivery(queue: queue, isStopPhrase: { _ in false })
        let (events, sink) = AsyncStream.makeStream(of: VoiceEvent.self)
        let expected = VoiceEvent.final("Open Atlas")
        queue.sync {
            delivery.send(expected, possibleOnset: true, to: sink)
            queue.asyncAfter(deadline: .now() + .seconds(1)) { sink.finish() }
        }
        var iterator = events.makeAsyncIterator()
        #expect(await iterator.next() == expected)
        queue.sync {
            delivery.release()
            sink.finish()
        }
        #expect(await iterator.next() == nil)
    }

    @Test func stopPartialFailureAndQuietBypassTheWait() async {
        let stop = "Could you stop?"
        let delivery = WhisperDelivery(queue: queue, isStopPhrase: { $0 == stop })
        let (events, sink) = AsyncStream.makeStream(of: VoiceEvent.self)
        let immediate: [VoiceEvent] = [
            .partial("Open"), .partial(stop), .final(stop), .failure("Decoder failed"), .discarded,
        ]
        queue.sync {
            for event in immediate {
                delivery.send(event, possibleOnset: true, to: sink)
                delivery.cancel()
            }
            delivery.send(.final("Open Atlas"), possibleOnset: false, to: sink)
            delivery.cancel()
            sink.finish()
        }
        var received: [VoiceEvent] = []
        for await event in events { received.append(event) }
        #expect(received == immediate + [.final("Open Atlas")])
    }

    @Test func quietReleasesOnlyTheCurrentFinal() async throws {
        let delivery = WhisperDelivery(queue: queue, isStopPhrase: { $0 == "stop" })
        let (events, sink) = AsyncStream.makeStream(of: VoiceEvent.self)
        try queue.sync {
            var detector = WhisperSegmenter()
            delivery.send(.final("Open Atlas"), possibleOnset: true, to: sink)
            delivery.cancel()
            _ = try detector.append(audio(1, voiced: true) + audio(7, voiced: false))
            #expect(detector.possibleOnset)
            delivery.send(.final("Type stop."), possibleOnset: detector.possibleOnset, to: sink)
            sink.yield(.level(0))
            _ = try detector.append(audio(1, voiced: false))
            #expect(!detector.possibleOnset)
            delivery.release()
            delivery.release()
            sink.finish()
        }
        var received: [VoiceEvent] = []
        for await event in events { received.append(event) }
        #expect(received == [.level(0), .final("Type stop.")])
    }
}
