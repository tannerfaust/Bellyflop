import Testing

@testable import Flight

@MainActor struct BrowserVisitTests {
    let spoken = "Open Safari and YouTube there."

    @Test func browserAndSiteCanComeInEitherOrder() throws {
        for phrase in [
            spoken, "Please open Safari and then go to YouTube", "Open Safari, and YouTube there!",
            "Open Safari and open You Tube in there", "Open Safari. Open YouTube there.",
            "Open YouTube in Safari", "Can you open YouTube on Safari?",
            "Visit https://www.youtube.com/ using Safari", "Open Safari, then visit www.youtube.com",
        ] {
            guard case .act(.visit(let visit)) = Command.parse(phrase) else {
                Issue.record("Missing browser route for \(phrase)")
                continue
            }
            #expect(visit.browser == .safari && visit.url.absoluteString == "https://www.youtube.com/")
            #expect(Command.suggestion(for: phrase) == nil)
        }
        for (phrase, browser, host) in [
            ("Go to GitHub in Firefox", "Firefox", "github.com"),
            ("Open Google Chrome and visit Wikipedia", "Google Chrome", "www.wikipedia.org"),
            ("Open example.org in Edge", "Microsoft Edge", "example.org"),
            ("Open Brave then go to Google Maps", "Brave Browser", "maps.google.com"),
        ] {
            guard case .act(.visit(let visit)) = Command.parse(phrase) else {
                Issue.record("Missing browser route for \(phrase)")
                continue
            }
            #expect(visit.browser.rawValue == browser && visit.url.host == host)
        }
    }

    @Test func explicitHTTPSPathsKeepCaseAndDoNotIncludePrivateQueryStrings() throws {
        let link = "https://docs.example.design/Projects/Notes_v2.1"
        for phrase in ["Go to \(link) in Firefox", "Open Firefox then visit \(link)"] {
            guard case .act(.visit(let visit)) = Command.parse(phrase) else {
                Issue.record("Missing link")
                continue
            }
            #expect(visit.url.absoluteString == link)
        }
        #expect(
            BrowserVisit.followUp("Now go to \(link) there", after: "Open Firefox") == "Open \(link) in Firefox"
        )
        for suffix in ["?key=secret", "#data", "/../hidden", "%2fmore", "//other.com", " and then sign up"] {
            if case .act(.visit) = Command.parse("Open \(link)\(suffix) in Safari") {
                Issue.record("Unexpected path")
            }
        }
    }

    @Test func ambiguousOrUntrustedInputDoesNotNavigate() {
        for phrase in [
            "Don't open Safari and YouTube there", "Open Safari and YouTube there if I say go",
            "Open Safari and YouTube there, then click Subscribe", "Open Safari or YouTube",
            "Open Safari and YouTube or Reddit", "Open Safari and YouTube, actually stop",
            "Open Safari and Notes", "Open Safari and YouTube please do not", "Open Safari then open Mail",
            "Open Safari and YouTube there there", "Open YouTube in Safari and Chrome",
            "Open “YouTube in Safari”", "Launch “Safari and YouTube there”", "Type: Open YouTube in Safari",
            "Open https://youtube.com@other.com in Safari", "Open https://youtube.com:123 in Safari",
            "Open http://youtube.com in Safari", "Open youtube.com/path in Safari",
            "Open javascript:alert(1) in Safari", "Open file:///tmp/example.com in Safari",
            "Open youtube.com?key=secret in Safari", "Open 127.0.0.1 in Safari",
            "Open you\u{200B}tube.com in Safari", "Open Safari and YouTube\nthere",
            "Open Safari and YouTube in Terminal", "Open youtube.com in Safari if ready",
        ] {
            if case .act(.visit) = Command.parse(phrase) { Issue.record("Unexpected visit for \(phrase)") }
        }
        #expect(Command.parse("Open Safari") == .act(.open("Safari")))
        #expect(Command.parse("Open “YouTube”") == .act(.open("YouTube")))
        #expect(throws: (any Error).self) {
            try Planner.decode(#"{"action":"visit","text":"https://example.org/"}"#)
        }
    }

    @Test(arguments: [false, true])
    func reviewOneDestinationAndNeverTypeIntoAnotherApp(classifier: Bool) async throws {
        let f = FlightFixture(classifier ? [#"{"verdict":"allow"}"#] : [])
        f.settings.mode = .assist
        f.settings.sight = .vision
        f.settings.classifier = classifier
        let review = try await f.approval(spoken)
        #expect(review.title == "Review · Safari" && review.detail == "Open https://www.youtube.com/ in Safari")
        #expect(f.mac.actions.isEmpty && f.mac.pins == 0)
        #expect(f.mac.captures == [.init(image: false, ocr: false)])
        #expect(f.model.requests.map(\.review) == (classifier ? [true] : []))
        if let check = f.model.requests.first {
            #expect(check.prompt.contains(spoken) && check.prompt.contains(review.detail) && check.jpeg == nil)
        }
        f.runner.approve(review)
        #expect(try await f.next() == .done("Sent https://www.youtube.com/ to Safari."))
        #expect(f.mac.actions.map(\.summary) == [review.detail])
    }

    @Test func fullAccessSkipsReviewsButKeepsSharingBudgetAndBlocks() async throws {
        let f = FlightFixture([#"{"verdict":"review"}"#, #"{"verdict":"block"}"#])
        f.settings.mode = .fullAccess
        f.settings.classifier = true
        f.settings.classifierSharing = .remote("checker.example")
        f.settings.maxCalls = 2
        let sharing = try await f.approval(spoken)
        try #require(sharing.kind == .sharing)
        #expect(f.model.requests.isEmpty && f.mac.actions.isEmpty)
        f.runner.approve(sharing)
        #expect(try await f.next() == .done("Sent https://www.youtube.com/ to Safari."))
        let action = try #require(f.mac.actions.first)
        #expect(Policy.decision(action, mode: .fullAccess, direct: false) == .block)
        let budget = try await f.approval("Type hello")
        try #require(budget.kind == .budget)
        f.runner.approve(budget)
        #expect(try await f.failure().contains("classifier"))
        #expect(f.mac.actions == [action])
        #expect(f.model.requests.count == 2)
    }

    @Test func guideAndDenialsRemainFinal() async throws {
        let f = FlightFixture([#"{"verdict":"block"}"#])
        f.settings.classifier = true
        f.settings.mode = .guide
        #expect(try await f.failure(spoken).contains("Guide mode"))
        #expect(f.mac.captures.isEmpty && f.model.requests.isEmpty)
        f.settings.mode = .assist
        #expect(try await f.failure(spoken).contains("classifier"))
        #expect(f.mac.actions.isEmpty && f.model.requests.count == 1)
    }
}
