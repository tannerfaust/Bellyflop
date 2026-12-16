import Flight
import Testing

@testable import Bellyflop

@MainActor @Suite(.timeLimit(.minutes(1))) struct SpeechCaptureTests {
    private final class Editor: Computer, Reasoner {
        var actions: [Action] = []
        var plans = 0
        var waiting: CheckedContinuation<Void, Never>?
        var target = VoiceTarget(pid: 41, displayID: 7)
        func clear() {}
        func observe(image: Bool, ocr: Bool) async throws -> Observation {
            Observation(app: "Page", pid: target.pid, displayID: target.displayID)
        }
        func perform(_ action: Action, on scene: Observation, pace: Pace) async throws {
            actions.append(action)
        }
        func predict(_ request: Request) async throws -> Reply {
            plans += 1
            return Reply(#"{"action":"answer","text":"Answer"}"#)
        }
        func settle(_ app: AppModel) async {
            if case .running = app.runner.phase { await withCheckedContinuation { waiting = $0 } }
        }
        func review(_ mode: Mode) async throws -> (AppModel, Approval) {
            let app = AppModel(preview: true)
            app.runner = Runner(computer: self, model: self)
            app.runner.onPhase = { [weak self] phase in
                if case .running = phase { return }
                self?.waiting?.resume()
                self?.waiting = nil
            }
            app.currentTarget = { self.target }
            app.preferences.mode = mode
            app.onVoice(.final("Type old"))
            await settle(app)
            guard case .approval(let old) = app.runner.phase else {
                throw FlightError.message("Missing initial review")
            }
            return (app, old)
        }
    }

    @Test(arguments: [Mode.review, .assist])
    func lostTypeOrCorrectionPrefixDoesNotLaunch(_ mode: Mode) async throws {
        for partial in [
            "Type Open Notes", "No, change that to Open Notes", "Actually, Open Notes",
            "Do not open Notes", "Please type Open Notes",
        ] {
            let editor = Editor()
            let (app, old) = try await editor.review(mode)
            defer { app.runner.stop() }
            app.onVoice(.speechBegan)
            app.onVoice(.partial(partial))
            app.onVoice(.partial("Open Notes"))
            app.onVoice(.final("Open Notes"))
            app.runner.approve(old)
            await editor.settle(app)
            #expect(app.runner.phase == .idle && !app.voiceIssue.isEmpty)
            #expect(editor.actions.isEmpty && editor.plans == 0)
            app.onVoice(.final("Open Notes"))
            await editor.settle(app)
            #expect(editor.actions == [.open("Notes")])
        }
    }

    @Test(arguments: [Mode.review, .assist])
    func aFreshLaunchSurvivesAnIncompletePrefixOrNoPartial(_ mode: Mode) async throws {
        for partial in [nil, "Op", "Please open", "Open Calendar"] {
            let editor = Editor()
            let (app, old) = try await editor.review(mode)
            defer { app.runner.stop() }
            if let partial {
                app.onVoice(.speechBegan)
                app.onVoice(.partial(partial))
            }
            app.onVoice(.final("Open Notes"))
            app.runner.approve(old)
            await editor.settle(app)
            #expect(editor.actions == [.open("Notes")] && editor.plans == 0)
        }
    }

    @Test(arguments: [Mode.review, .assist])
    func firstPartialWithdrawsPriorReviewAndExplicitTypeStillNeedsApproval(_ mode: Mode) async throws {
        let editor = Editor()
        let (app, old) = try await editor.review(mode)
        defer { app.runner.stop() }
        app.onVoice(.partial("No, change that"))
        app.runner.approve(old)
        await editor.settle(app)
        #expect(app.runner.phase == .paused && editor.actions.isEmpty)
        app.onVoice(.final("Type Open Notes"))
        await editor.settle(app)
        guard case .approval(let fresh) = app.runner.phase else {
            Issue.record("Expected a new review")
            return
        }
        #expect(fresh.id != old.id && editor.actions.isEmpty)
        app.runner.approve(fresh)
        await editor.settle(app)
        #expect(editor.actions == [.type("Open Notes")] && editor.plans == 0)
    }

    @Test(arguments: [Mode.review, .assist])
    func staleFinalAfterResumeAndPauseCannotLaunch(_ mode: Mode) async throws {
        let editor = Editor()
        let (app, _) = try await editor.review(mode)
        defer { app.runner.stop() }
        app.onVoice(.speechBegan)
        app.resume()
        app.runner.pause()
        app.onVoice(.final("Open Notes"))
        await editor.settle(app)
        #expect(app.runner.phase == .paused && editor.actions.isEmpty)
        app.onVoice(.final("Please stop!"))
        #expect(app.runner.phase == .idle)
    }

    @Test(arguments: [Mode.review, .assist])
    func finalOnlyTypeDoesNotSilentlyRetargetAnotherApp(_ mode: Mode) async throws {
        let editor = Editor()
        let (app, old) = try await editor.review(mode)
        defer { app.runner.stop() }
        editor.target = VoiceTarget(pid: 47, displayID: 7)
        app.onVoice(.final("Type something"))
        app.runner.approve(old)
        await editor.settle(app)
        #expect(app.runner.phase == .idle && editor.actions.isEmpty)
        #expect(app.draft == "Type something" && !app.voiceIssue.isEmpty)
    }

    @Test(arguments: [Mode.review, .assist])
    func unannouncedAmbiguityStaysLocal(_ mode: Mode) async throws {
        let editor = Editor()
        let (app, old) = try await editor.review(mode)
        defer { app.runner.stop() }
        app.onVoice(.final("Actually, something."))
        app.runner.approve(old)
        await editor.settle(app)
        #expect(app.runner.phase == .idle && editor.actions.isEmpty && editor.plans == 0)
        #expect(!app.voiceIssue.isEmpty)
    }
}
