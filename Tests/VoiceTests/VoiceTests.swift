import Foundation
import Speech
import Testing

@testable import Voice

@Suite("Voice endpoint")
struct UtteranceTests {
    @Test func revisionsAndRepeatedHypotheses() {
        var turn = Utterance(started: 100)
        #expect(turn.transcription("   ", final: false, at: 100).isEmpty)
        #expect(turn.transcription(" click ", final: false, at: 101) == [.speechBegan, .partial("click")])
        #expect(turn.transcription("click here", final: false, at: 101.75) == [.partial("click here")])
        #expect(turn.observe(decibels: -70, at: 102) == .listen)
        #expect(turn.transcription("click here", final: false, at: 102.5).isEmpty)
        #expect(turn.observe(decibels: -70, at: 102.6) == .finish)
        #expect(turn.observe(decibels: -70, at: 102.7) == .listen)
        #expect(turn.transcription("click there", final: true, at: 102.8) == [.final("click there")])
    }

    @Test func firstMeaningfulPartialSignalsSpeechOncePerTurn() {
        var turn = Utterance(started: 0)
        #expect(turn.transcription("…!", final: false, at: 0).isEmpty)
        #expect(turn.transcription("开", final: false, at: 0.2) == [.speechBegan, .partial("开")])
        #expect(turn.transcription("", final: false, at: 0.3) == [.partial("")])
        #expect(turn.transcription("打开", final: false, at: 0.4) == [.partial("打开")])
        #expect(turn.transcription("打开", final: true, at: 0.6) == [.final("打开")])
        turn = Utterance(started: 1)
        #expect(turn.transcription("2", final: false, at: 1.1) == [.speechBegan, .partial("2")])
        turn = Utterance(started: 2)
        #expect(turn.transcription("stop", final: true, at: 2.2) == [.final("stop")])
    }

    @Test func activeSpeechDefersEndpoint() {
        var turn = Utterance(started: 42)
        _ = turn.transcription("red", final: false, at: 42)
        #expect(turn.observe(decibels: -16, at: 43) == .listen)
        #expect(turn.observe(decibels: -58, at: 43.5) == .listen)
        #expect(turn.observe(decibels: -58, at: 43.7) == .finish)
        #expect(turn.observe(decibels: -58, at: 45.8) == .timedOut)
    }

    @Test func idleRenewalNeverInventsACommand() {
        var turn = Utterance(started: 100)
        #expect(turn.observe(decibels: -90, at: 150) == .listen)
        #expect(turn.observe(decibels: -90, at: 155) == .finish)
        #expect(turn.transcription(" ", final: true, at: 155.1).isEmpty)
    }

    @Test func blankCorrectionDropsPartial() {
        var turn = Utterance(started: 30)
        _ = turn.transcription("don't", final: false, at: 31)
        #expect(turn.transcription("", final: false, at: 31.1) == [.partial("")])
        #expect(turn.observe(decibels: -70, at: 32) == .listen)
        #expect(turn.transcription("", final: true, at: 32.1) == [.discarded])
    }

    @Test func meterHandlesClippingAndMissingLevels() {
        #expect(Utterance.level(decibels: -96) == 0)
        #expect(Utterance.level(decibels: -33) == 0.5)
        #expect(Utterance.level(decibels: 1) == 1)
        #expect(Utterance.level(decibels: .nan) == 0)
        #expect(Utterance.level(decibels: -.infinity) == 0)
    }

    @Test func everyRequestStaysOnDevice() {
        let request = Microphone.newRequest()
        #expect(request.requiresOnDeviceRecognition)
        #expect(request.shouldReportPartialResults)
    }

    @Test func actionableSpeechErrors() {
        #expect(Microphone.explanation(for: NSError(domain: "kLSRErrorDomain", code: 102)).contains("Install"))
        #expect(
            Microphone.explanation(for: NSError(domain: "kLSRErrorDomain", code: 201)).contains("Dictation"))
        #expect(
            Microphone.explanation(for: NSError(domain: "kAFAssistantErrorDomain", code: 1700)).contains(
                "Allow"))
        #expect(Microphone.explanation(for: NSError(domain: "other", code: 102)).contains("stopped"))
    }
}

private final class SimulatedInput: VoiceSource {
    typealias Start = (Locale, AsyncStream<VoiceEvent>.Continuation)
    let starts = AsyncStream.makeStream(of: Start.self)
    let stops = AsyncStream.makeStream(of: Void.self)

    func start(locale: Locale, sink: AsyncStream<VoiceEvent>.Continuation) {
        starts.continuation.yield((locale, sink))
    }

    let resets = AsyncStream.makeStream(of: UUID.self)
    func resetTurn(_ id: UUID) { resets.continuation.yield(id) }
    func stop() { stops.continuation.yield(()) }
}

@MainActor
@Suite("Voice lifecycle", .timeLimit(.minutes(1)))
struct VoiceControllerTests {
    @Test func continuousSpeechAndStop() async throws {
        let input = SimulatedInput()
        let voice = VoiceController(source: input) { _ in }
        let events = AsyncStream.makeStream(of: VoiceEvent.self)
        voice.onEvent = { events.continuation.yield($0) }
        var starts = input.starts.stream.makeAsyncIterator()
        var received = events.stream.makeAsyncIterator()
        #expect(!voice.isStarting && !voice.isListening)
        let locale = Locale(identifier: "ru-RU")
        voice.start(locale: locale)
        voice.start(locale: Locale(identifier: "en-US"))
        #expect(voice.isStarting)
        let (selected, sink) = try #require(await starts.next())
        #expect(selected == locale)
        let transcript: [VoiceEvent] = [
            .listening(true), .level(0.51), .speechBegan, .partial("открой"), .final("открой Notes"),
            .speechBegan, .final("стоп"),
        ]
        for event in transcript {
            sink.yield(event)
            #expect(await received.next() == event)
        }
        #expect(voice.isListening && !voice.isStarting)
        sink.yield(.speechBegan)
        sink.yield(.final("discard"))
        voice.stop()
        voice.stop()
        #expect(await received.next() == .listening(false))
        #expect(!voice.isListening && !voice.isStarting)
        voice.start(locale: Locale(identifier: "es-ES"))
        let (nextLocale, next) = try #require(await starts.next())
        #expect(nextLocale.identifier == "es-ES")
        sink.yield(.failure("late failure"))
        next.yield(.listening(true))
        #expect(await received.next() == .listening(true))
        voice.stop()
    }

    @Test func resetMarksTheBoundaryWithoutStoppingCapture() async throws {
        let input = SimulatedInput()
        let voice = VoiceController(source: input) { _ in }
        let events = AsyncStream.makeStream(of: VoiceEvent.self)
        voice.onEvent = { events.continuation.yield($0) }
        var starts = input.starts.stream.makeAsyncIterator()
        var resets = input.resets.stream.makeAsyncIterator()
        var received = events.stream.makeAsyncIterator()
        #expect(voice.resetTurn() == nil)
        voice.start()
        defer { voice.stop() }
        let (_, sink) = try #require(await starts.next())
        sink.yield(.listening(true))
        #expect(await received.next() == .listening(true))
        sink.yield(.final("Older phrase"))
        let boundary = try #require(voice.resetTurn())
        #expect(await resets.next() == boundary)
        sink.yield(.turnReset(boundary))
        sink.yield(.final("New phrase"))
        #expect(await received.next() == .final("Older phrase"))
        #expect(await received.next() == .turnReset(boundary))
        #expect(await received.next() == .final("New phrase"))
        #expect(voice.isListening)
    }

    @Test func permissionFailureNeverOpensMicrophone() async {
        let input = SimulatedInput()
        let voice = VoiceController(source: input) { _ in throw VoiceError("Denied") }
        let events = AsyncStream.makeStream(of: VoiceEvent.self)
        voice.onEvent = { events.continuation.yield($0) }
        var received = events.stream.makeAsyncIterator()
        voice.start()
        #expect(await received.next() == .listening(false))
        #expect(await received.next() == .failure("Denied"))
        input.starts.continuation.finish()
        var starts = input.starts.stream.makeAsyncIterator()
        #expect(await starts.next() == nil)
        #expect(!voice.isListening && !voice.isStarting)
    }

    @Test func stopWhilePermissionIsPending() async throws {
        let input = SimulatedInput()
        let prompts = AsyncStream.makeStream(of: CheckedContinuation<Void, Never>.self)
        let voice = VoiceController(source: input) { _ in
            await withCheckedContinuation { prompts.continuation.yield($0) }
        }
        var authorizations = prompts.stream.makeAsyncIterator()
        var starts = input.starts.stream.makeAsyncIterator()
        voice.start(locale: Locale(identifier: "en-US"))
        let stale = try #require(await authorizations.next())
        voice.stop()
        stale.resume()
        voice.start(locale: Locale(identifier: "fr-FR"))
        let active = try #require(await authorizations.next())
        active.resume()
        let (locale, _) = try #require(await starts.next())
        #expect(locale.identifier == "fr-FR")
        voice.stop()
    }

    @Test func deviceFailureStopsCapture() async throws {
        let input = SimulatedInput()
        let voice = VoiceController(source: input) { _ in }
        let events = AsyncStream.makeStream(of: VoiceEvent.self)
        voice.onEvent = { events.continuation.yield($0) }
        var starts = input.starts.stream.makeAsyncIterator()
        var stops = input.stops.stream.makeAsyncIterator()
        var received = events.stream.makeAsyncIterator()
        voice.start()
        let (_, sink) = try #require(await starts.next())
        sink.yield(.listening(true))
        sink.yield(.failure("Disconnected"))
        #expect(await received.next() == .listening(true))
        #expect(await received.next() == .listening(false))
        #expect(await received.next() == .failure("Disconnected"))
        #expect(await stops.next() != nil)
        #expect(!voice.isListening && !voice.isStarting)
    }
}
