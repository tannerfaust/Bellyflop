import Testing

@testable import Flight

@Suite("Offline command suggestions", .timeLimit(.minutes(1)))
struct IntentEvaluationTests {
    // Keep the evaluation phrases independent of the classifier's examples.
    // An abstention costs coverage. A different operation or argument is a failure.
    private static let requests: [(String, Command)] = [
        ("Bring up Calculator", .act(.open("Calculator"))),
        ("Could you pull up Notes?", .act(.open("Notes"))),
        ("start up Calendar", .act(.open("Calendar"))),
        ("Please start TextEdit", .act(.open("TextEdit"))),
        ("Would you bring up QuickTime Player?", .act(.open("QuickTime Player"))),
        ("I'd like to launch Maps", .act(.open("Maps"))),
        ("Move up a little", .act(.scroll(-540, at: nil))),
        ("Can you scroll down a touch?", .act(.scroll(540, at: nil))),
        ("Scroll the page up please", .act(.scroll(-540, at: nil))),
        ("Go down a little on this page", .act(.scroll(540, at: nil))),
        ("Please scroll a bit up", .act(.scroll(-540, at: nil))),
        ("Move this page down slightly", .act(.scroll(540, at: nil))),
        ("Where is Page Setup?", .locate("Page Setup", .pointer)),
        ("Where is Export PDF?", .locate("Export PDF", .pointer)),
        ("Where’s Import?", .locate("Import", .pointer)),
        ("Can you point me to Track Changes?", .locate("Track Changes", .pointer)),
        ("Where can I find Café Nord?", .locate("Café Nord", .pointer)),
        ("Please point out New Folder", .locate("New Folder", .pointer)),
        ("Where is View Details?", .locate("View Details", .pointer)),
        ("Where on the screen is Sort By?", .locate("Sort By", .pointer)),
        ("Can you read this screen?", .read),
        ("Read what's on my screen", .read),
        ("Look for August on this page", .find("August")),
        ("Find Team Plan on this page", .find("Team Plan")),
    ]

    private static let abstain = [
        // Negation and corrections.
        "Don't bring up Calculator", "Please don’t scroll down", "Never start TextEdit",
        "Could you not pull up Notes?", "Bring up Calculator? Actually no.",
        "No, cancel that", "Forget my request to start Calendar", "Not Notes, Maps",
        // Multiple requests, alternatives and conditions.
        "Bring up Calendar then scroll down", "Pull up Notes and Mail",
        "Move down a bit or go up", "Where is Export PDF and can you click it?",
        "Bring up Calculator\nPress Return", "Start Maps if the file exists",
        // Quoted language, questions about phrasing and payloads.
        "“Bring up Calculator”", "He said ‘move down a bit’", "What does bring up Notes mean?",
        "Translate “where is Import?”", "Copy the phrase start TextEdit",
        "Bring up https://example.invalid/Notes", "Bring up /tmp/Calendar",
        "Where is user@example.invalid?", "Where is the text \"scroll down\"?",
        // Near misses, incomplete directions and unrelated uses of the same words.
        "Bring up Safrai", "Start Calender", "Move dwn a bit", "Where iz Export?",
        "Bring up", "Move a little", "Where is it?", "I need to move up a meeting",
        "The notes mention Calendar", "How do I start a business?", "",
    ]

    @Test func measureCorrectCoverageAndCheckEveryOfferedArgument() throws {
        var exact = 0
        var gained = 0
        for (input, wanted) in Self.requests {
            let direct = Command.parse(input)
            let offer = Command.suggestion(for: input)
            #expect(offer == Command.suggestion(for: input), "Unstable offer for \(input)")
            if direct != .model {
                #expect(direct == wanted, "Different direct command for \(input)")
                #expect(offer == nil, "Already supports \(input)")
                if direct == wanted { exact += 1 }
                continue
            }
            guard let offer else { continue }
            let candidate = Command.parse(offer)
            #expect(candidate == wanted, "\(input) produced \(offer)")
            #expect(Command.parse(offer) == candidate)
            #expect(Command.suggestion(for: offer) == nil, "Another suggestion for \(offer)")
            if case .act(let action) = candidate { try action.validate() }
            if candidate == wanted { gained += 1 }
        }
        print(
            "Intent coverage · \(exact) exact, \(gained) added, \(exact + gained)/\(Self.requests.count) total")
        #expect(exact + gained > 0)
    }

    @Test func unsafeOrUnclearRequestsDoNotInheritAnEarlierOffer() throws {
        let initial = try #require(Command.suggestion(for: "move down a bit"))
        for input in Self.abstain {
            let direct = Command.parse(input)
            #expect(direct == .model || direct == .stop, "Unexpected direct route for \(input)")
            #expect(Command.suggestion(for: input) == nil, "Unexpected offer for \(input)")
            #expect(Command.suggestion(for: "move down a bit") == initial)
        }
    }

    @Test func editingAnAcceptedPhraseIntoDataOrAMixedRequestClearsTheOffer() {
        let seeds = ["move down a bit", "bring up Safari", "Where is Save?"] + Self.requests.map(\.0)
        for seed in seeds {
            guard let offer = Command.suggestion(for: seed) else { continue }
            for edit in [
                "Don't \(seed)", "“\(seed)”", "Type: \(seed)", "Copy the words \(seed)",
                "\(seed) or open Notes", "\(seed) then press Return", "\(seed)\nType another line",
            ] {
                #expect(Command.suggestion(for: edit) == nil, "Unexpected offer for \(edit)")
            }
            #expect(Command.suggestion(for: seed) == offer)
        }
    }

    @Test func alreadySupportedCommandsKeepTheirMeaning() {
        let supported: [(String, Command)] = [
            ("Stop now!", .stop), ("Cancel", .stop), ("Стоп", .stop),
            ("Could you open Safari?", .act(.open("Safari"))),
            ("Scroll down", .act(.scroll(540, at: nil))),
            ("Point to Save As", .locate("Save As", .pointer)),
            ("Search this page for Bring up Notes", .find("Bring up Notes")),
            ("Press cmd+f", .act(.key("cmd+f"))),
            ("Type: Don't start Maps!", .act(.type("Don't start Maps!"))),
            ("Type move down a bit, then stop.", .act(.type("move down a bit, then stop."))),
        ]
        for (input, wanted) in supported {
            #expect(Command.parse(input) == wanted)
            #expect(Command.suggestion(for: input) == nil)
        }
    }

    @MainActor @Test func pointerDraftAndDirectQuestionBothPreferSaveOverStatusText() async throws {
        let f = FlightFixture()
        defer { f.runner.stop() }
        f.settings.mode = .guide
        f.settings.sight = .text
        f.settings.destination = "planner.example.invalid"
        f.mac.labels = "[60,80] Save is disabled\n[370,255] Save"
        let draft = try #require(Command.suggestion(for: "Where is Save?"))
        try #require(Command.parse(draft) == .locate("Save", .pointer))
        #expect(Command.suggestion(for: draft) == nil)
        for input in ["Show me where Save is", draft] {
            guard case .done = try await f.next(input) else {
                Issue.record("Expected a local pointer for \(input)")
                return
            }
        }
        let pointer = Action.mark(Mark(.pointer, at: Point(370, 255), text: "Save"))
        #expect(f.mac.actions == [pointer, pointer])
        #expect(f.mac.captures.count == 2 && f.model.requests.isEmpty && f.yielded == 0)
    }

    @MainActor @Test func submittedSuggestionStillHonorsGuideSharingAndRevisedApproval() async throws {
        let review = #"{"verdict":"review"}"#
        let f = FlightFixture([review, review])
        defer { f.runner.stop() }
        let draft = try #require(Command.suggestion(for: "move down a bit"))
        try #require(Command.parse(draft) == .act(.scroll(540, at: nil)))
        #expect(Command.suggestion(for: draft) == nil)
        #expect(f.mac.captures.isEmpty && f.mac.actions.isEmpty && f.model.requests.isEmpty)

        f.settings.mode = .guide
        _ = try await f.failure(draft)
        #expect(f.mac.actions.isEmpty && f.model.requests.isEmpty)

        f.settings.mode = .review
        f.settings.classifier = true
        f.settings.destination = "review.example.invalid"
        let sharing = try await f.approval(draft)
        try #require(sharing.kind == .sharing && f.model.requests.isEmpty)
        f.runner.approve(sharing)
        let old = try await f.approval()
        let revised = try await f.approval("Scroll up")
        try #require(old.kind == .action && revised.kind == .action && old.id != revised.id)
        f.runner.approve(old)
        #expect(f.runner.phase == .approval(revised) && f.mac.actions.isEmpty)
        f.runner.approve(revised)
        guard case .done = try await f.next() else {
            Issue.record("The revised scroll did not complete")
            return
        }
        #expect(f.mac.actions == [.scroll(-540, at: nil)])
        #expect(f.model.requests.map(\.review) == [true, true])

        // A later planner request should see the correction, never the withdrawn draft.
        f.settings.classifier = false
        f.settings.destination = nil
        f.model.replies.append(Reply(#"{"action":"answer","text":"Use the chart tool."}"#))
        _ = try await f.next("How do I make a chart?")
        let followUp = try #require(f.model.requests.last)
        #expect(!followUp.review && followUp.prompt.contains("Scroll up"))
        #expect(!followUp.prompt.contains(draft))
    }
}
