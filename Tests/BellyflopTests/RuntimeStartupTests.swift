import Flight
import Foundation
import Testing

@testable import Bellyflop

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct RuntimeStartupTests {
    @MainActor private final class Fixture {
        var launches = 0
        var checks = 0
        var stops = 0
        var alive = true
        var check: @MainActor () async throws -> Void = {}
        let held = AsyncStream.makeStream(of: Bool.self)

        func runtime(limit: Duration = .seconds(4)) -> Runtime {
            Runtime(startupLimit: limit) { [self] in
                launches += 1
                return Runtime.Server(
                    isRunning: { self.alive },
                    check: {
                        self.checks += 1
                        try await self.check()
                    },
                    terminate: { self.stops += 1 })
            }
        }

        func startUntilHeld(_ runtime: Runtime) async throws -> Task<Void, Error> {
            let pending = Task {
                defer { held.continuation.finish() }
                try await runtime.start()
            }
            var stream = held.stream.makeAsyncIterator()
            try #require(await stream.next() == true)
            return pending
        }

        func holdFirstCheck() -> Task<Void, Never> {
            // A late reply ignores client cancellation, but even a broken timeout
            // cannot leave the fixture waiting forever.
            let reply = Task<Void, Never> { try? await Task.sleep(for: .seconds(5)) }
            check = { [weak self] in
                guard let self, checks == 1 else { return }
                held.continuation.yield(true)
                await reply.value
            }
            return reply
        }
    }

    @Test func aStalledProbeCannotExtendTheStartupBudget() async throws {
        let f = Fixture()
        let reply = f.holdFirstCheck()
        defer { reply.cancel() }
        let runtime = f.runtime(limit: .milliseconds(750))
        let start = ContinuousClock.now
        let pending = try await f.startUntilHeld(runtime)
        await #expect(throws: FlightError.self) { try await pending.value }
        #expect(start.duration(to: .now) < .seconds(3))
        #expect(f.stops == 1 && f.checks == 1)
    }

    @Test func repeatedMissesShareOneDeadline() async {
        let f = Fixture()
        f.check = {
            try await Task.sleep(for: .milliseconds(80))
            throw URLError(.cannotConnectToHost)
        }
        let runtime = f.runtime(limit: .milliseconds(800))
        let start = ContinuousClock.now
        await #expect(throws: FlightError.self) { try await runtime.start() }
        #expect(start.duration(to: .now) < .seconds(3))
        #expect((1...4).contains(f.checks) && f.stops == 1)
    }

    @Test func aSlowSuccessfulRetryIsReused() async throws {
        let f = Fixture()
        f.check = { [weak f] in
            if f?.checks == 1 { throw URLError(.cannotConnectToHost) }
            try await Task.sleep(for: .milliseconds(80))
        }
        let runtime = f.runtime()
        try await runtime.start()
        try await runtime.start()
        #expect(f.launches == 1 && f.checks == 2 && f.stops == 0)
        runtime.stop()
        #expect(f.stops == 1)
    }

    @Test(arguments: [true, false])
    func stopOrLastCancellationAllowsImmediateRetry(_ stop: Bool) async throws {
        let f = Fixture()
        let reply = f.holdFirstCheck()
        defer { reply.cancel() }
        let runtime = f.runtime()
        defer { runtime.stop() }
        let pending = try await f.startUntilHeld(runtime)
        if stop { runtime.stop() } else { pending.cancel() }
        await #expect(throws: CancellationError.self) { try await pending.value }
        #expect(f.stops == 1)
        let retry = Task { try await runtime.start() }
        reply.cancel()
        try await retry.value
        #expect(f.launches == 2 && f.checks == 2 && f.stops == 1)
    }

    @Test func cancellationDoesNotStopAnotherCaller() async throws {
        let f = Fixture()
        let reply = f.holdFirstCheck()
        defer { reply.cancel() }
        let runtime = f.runtime()
        defer { runtime.stop() }
        let first = try await f.startUntilHeld(runtime)
        let joined = AsyncStream.makeStream(of: Void.self)
        let second = Task {
            joined.continuation.yield()
            try await runtime.start()
        }
        var arrivals = joined.stream.makeAsyncIterator()
        _ = await arrivals.next()
        first.cancel()
        await #expect(throws: CancellationError.self) { try await first.value }
        #expect(f.stops == 0)
        reply.cancel()
        try await second.value
        #expect(f.launches == 1 && f.checks == 1 && f.stops == 0)
    }

    @Test func aListingFromAnotherProcessCannotEstablishReadiness() async {
        let f = Fixture()
        f.check = { [weak f] in f?.alive = false }
        let runtime = f.runtime()
        await #expect(throws: FlightError.self) { try await runtime.start() }
        #expect(f.checks == 1 && f.stops == 0)
    }
}
