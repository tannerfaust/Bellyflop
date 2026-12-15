import Testing

/// Synthetic closures only. No pad, permissions, microphone or input events.
@MainActor struct FieldBatchTests {
    private struct LostFocus: Error {}

    @Test func interruptedPassPreventsEveryLaterLaunch() async throws {
        let batch = FieldBatch()
        var launches = 0
        try await batch.run { launches += 1 }
        do {
            try await batch.run {
                launches += 1
                throw LostFocus()
            }
            Issue.record("Lost the cause of the interruption.")
        } catch is LostFocus {}
        for _ in 0..<2 {
            do {
                try await batch.run { launches += 1 }
                Issue.record("Started another pad after losing focus.")
            } catch is FieldBatch.Stopped {}
        }
        #expect(launches == 2)
        try await FieldBatch().run { launches += 1 }
        #expect(launches == 3)
    }

    @Test func cancellationBeforeLaunchOrDuringCheckStopsTheBatch() async throws {
        for cancelEarly in [true, false] {
            let batch = FieldBatch()
            var launches = 0
            let pass = Task { @MainActor in
                try await batch.run {
                    launches += 1
                    // A callback can finish normally despite the controller being cancelled.
                    withUnsafeCurrentTask { $0?.cancel() }
                }
            }
            if cancelEarly { pass.cancel() }
            do {
                try await pass.value
                Issue.record("Cancellation went unnoticed.")
            } catch is CancellationError {}
            do {
                try await batch.run { launches += 1 }
                Issue.record("A cancelled batch reopened the pad.")
            } catch is FieldBatch.Stopped {}
            #expect(launches == (cancelEarly ? 0 : 1))
        }
    }

    @Test func onlyOnePassAtATimeCanOpenAPad() async throws {
        let batch = FieldBatch()
        var launches = 0
        try await batch.run {
            launches += 1
            do {
                try await batch.run { launches += 1 }
                Issue.record("Two pads overlapped.")
            } catch is FieldBatch.Stopped {}
        }
        try await batch.run { launches += 1 }
        #expect(launches == 2)
    }
}
