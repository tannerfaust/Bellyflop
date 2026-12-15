import Combine
import Flight
import Testing

@testable import Bellyflop

@MainActor
@Suite("Practice session", .timeLimit(.minutes(1)))
struct PracticeSessionTests {
    private final class PaletteModel: Reasoner {
        var requests: [Request] = []
        func predict(_ request: Request) async throws -> Reply {
            requests.append(request)
            if request.review { return Reply(#"{"verdict":"allow"}"#) }
            if request.prompt.contains("Applied Coral\n") {
                return Reply(#"{"action":"answer","text":"Done"}"#)
            }
            if request.prompt.contains("Selected Coral\n") {
                return Reply(#"{"action":"click","x":550,"y":805}"#)
            }
            return Reply(#"{"action":"click","x":500,"y":435}"#)
        }
    }

    private func nextDecision(_ drill: Practice) async throws -> Approval {
        for await phase in drill.$phase.values {
            if case .approval(let request) = phase { return request }
            if case .running = phase { continue }
            throw FlightError.message("Expected review, got \(phase)")
        }
        throw FlightError.message("Practice ended before review")
    }

    @Test func approvalDistinguishesTwoPortsOnTheSameHost() async throws {
        let drill = Practice()
        defer { drill.reset() }
        var config = Preferences()
        config.planner = Route(.compatible)
        config.classifier = Route(.compatible)
        config.planner.url = "https://models.example.invalid:443/v1"
        config.classifier.url = "https://models.example.invalid:8443/v1"
        config.useClassifier = true
        drill.begin(reasoner: PaletteModel(), config: config, vision: false)
        _ = try await nextDecision(drill)
        #expect(drill.status.contains("Planner at models.example.invalid receives"))
        #expect(drill.status.contains("Classifier at models.example.invalid:8443 receives"))
        config.classifier.url = "https://user:secret@example.invalid:8443/v1"
        #expect(config.classifier.host == "Invalid address")
    }

    @Test func bothRecipientsAreNamedBeforeAnyCaptureOrRequest() async throws {
        let drill = Practice()
        defer { drill.reset() }
        let model = PaletteModel()
        var config = Preferences()
        config.planner = Route(.openAI)
        config.classifier = Route(.anthropic)
        config.useClassifier = true
        drill.begin(reasoner: model, config: config, vision: true)
        let check = try await nextDecision(drill)
        #expect(check.kind == .sharing)
        #expect(drill.status.contains("Planner at api.openai.com"))
        #expect(drill.status.contains("Classifier at api.anthropic.com"))
        #expect(drill.status.contains("palette image"))
        #expect(model.requests.isEmpty)
    }

    @Test func practiceIsIsolatedAndChecksTheActualResult() async throws {
        let drill = Practice()
        defer { drill.reset() }
        let model = PaletteModel()
        var config = Preferences()
        config.pace = .fast
        config.instructions = "synthetic-personal-setting"
        config.rules = "synthetic-work-rule"
        config.useClassifier = true
        config.classifier = Route(.compatible)
        config.classifier.url = "https://review.example.invalid/v1"

        drill.begin(reasoner: model, config: config, vision: false)
        let cancelled = try await nextDecision(drill)
        #expect(cancelled.kind == .sharing)
        #expect(drill.status.contains("review.example.invalid"))
        #expect(drill.status.contains("Classifier"))
        drill.reset()
        drill.accept(cancelled)
        #expect(model.requests.isEmpty && drill.selection == nil)

        drill.begin(reasoner: model, config: config, vision: false)
        let sharing = try await nextDecision(drill)
        #expect(sharing.id != cancelled.id && model.requests.isEmpty)
        drill.accept(sharing)
        for target in [Point(500, 435), Point(550, 805)] {
            let proposal = try await nextDecision(drill)
            try #require(proposal.kind == .action && proposal.point == target)
            drill.accept(proposal)
        }
        for await phase in drill.$phase.values {
            if case .running = phase { continue }
            #expect(phase == .done("Done"))
            break
        }
        #expect(drill.applied?.name == "Coral")
        #expect(model.requests.map(\.review) == [false, true, false, true, false])
        #expect(model.requests.allSatisfy { $0.jpeg == nil && !($0.prompt + $0.system).contains("synthetic-") })
        #expect(model.requests.last?.prompt.contains("Applied Coral\n") == true)
    }
}
