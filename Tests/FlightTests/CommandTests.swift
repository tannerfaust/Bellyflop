import Foundation
import Testing

@testable import Flight

@Suite("Local commands")
struct CommandTests {
    @Test func routesExplicitInstructionsWithoutChangingTypedText() {
        let examples: [(String, Command)] = [
            ("  OPEN QuickTime Player ", .act(.open("QuickTime Player"))),
            ("Please open the calculator on my computer.", .act(.open("calculator"))),
            ("Press return.", .act(.key("return"))),
            ("Launch Notes", .act(.open("Notes"))),
            ("Type Étude №3 · Люди?", .act(.type("Étude №3 · Люди?"))),
            ("Press Command Shift G", .act(.key("cmd+shift+g"))),
            ("Press cmd+f", .act(.key("cmd+f"))),
            ("Scroll up!", .act(.scroll(-540, at: nil))),
            ("scroll down", .act(.scroll(540, at: nil))),
            ("point to Edit", .locate("Edit", .pointer)),
            ("Show me where Preferences", .locate("Preferences", .pointer)),
            ("circle One", .locate("One", .circle)),
            ("box In progress", .locate("In progress", .box)),
            ("click Save As", .locate("Save As", nil)),
            ("watch for Ready", .watch("Ready")),
            ("Read the screen.", .read),
            ("note Try this", .act(.mark(Mark(.note, at: Point(500, 300), text: "Try this")))),
            ("point here", .act(.mark(Mark(.pointer, at: Point(500, 500))))),
            ("clear annotations", .act(.clear)),
            ("?", .act(.answer(Command.help))),
            ("cancel", .stop), (" СТОП! ", .stop), ("Bellyflop stop", .stop),
            ("type stop", .act(.type("stop"))),
        ]
        for (input, expected) in examples {
            #expect(Command.parse(input) == expected, "\(input)")
        }
    }

    @Test func compoundOrUnsupportedCommandsRequireInterpretation() {
        for input in [
            "open Notes and find May", "open example.org", "open /tmp",
            "click", "press impossible", "press", "watch for", "type", "Where is File?",
        ] {
            #expect(Command.parse(input) == .model, "\(input)")
        }
    }

    @Test func boundedInput() {
        let origin = Point(0, 0)
        let corner = Point(1000, 1000)
        let invalid: [Action] = [
            .open("  "), .open("../Other"), .open("app:name"), .open("/Applications"),
            .open("a\\b"), .open("A\tB"), .open(String(repeating: "a", count: 81)),
            .move(Point(1001, 0)), .drag(Point(-1, 0), origin), .drag(origin, Point(0, -1)),
            .click(origin, count: 0, right: false), .click(corner, count: 2, right: true),
            .click(origin, count: 3, right: false), .scroll(0, at: corner),
            .scroll(Int.min, at: nil), .scroll(2401, at: nil), .scroll(2, at: Point(0, 1001)),
            .type(""), .type("text\nnext"), .type("one\rtwo"), .type("a\tb"), .type("\0"),
            .type(String(repeating: "é", count: 2001)),
            .key("cmd++a"), .key("cmd+"), .key("cmd+ctrl+shift+option+a"), .key("win+s"), .key("é"),
            .key("\n"), .key("cmd+\t"),
            .mark(Mark(.pointer, at: Point(Int.max, 0))),
            .mark(Mark(.circle, at: corner, to: Point(50, -1))),
            .mark(Mark(.note, at: corner, text: String(repeating: "a", count: 501))),
            .wait(99), .wait(5001), .answer(" "), .ask(String(repeating: "x", count: 8001)),
        ]
        for action in invalid {
            #expect(throws: FlightError.self) { try action.validate() }
        }
    }

    @Test func acceptsBoundaryValues() throws {
        let valid: [Action] = [
            .move(Point(0, 1000)), .click(Point(1000, 0), count: 2, right: false),
            .scroll(-2400, at: nil), .scroll(2400, at: Point(0, 0)), .wait(100), .wait(5000),
            .key("cmd+shift+a"), .key("option+left"), .key("delete"),
            .type(String(repeating: "é", count: 2000)), .type("日本語"), .open("Maps"),
        ]
        for action in valid { try action.validate() }
    }

    @Test func unicodeLineAndParagraphSeparatorsCannotSubmitAnotherLine() {
        for separator in ["\u{2028}", "\u{2029}"] {
            let text = "draft" + separator + "new line"
            #expect(throws: FlightError.self) { try Action.type(text).validate() }
        }
    }

    @Test func labelsPreserveCoordinatesAndPreferExactWords() {
        let labels = LabelMap(
            """
            [1, 7] Save As
            missing
            [11,12] Sávé…
            [13,14] “SAVE”
            [1000,0] Save!
            [hey,16] malformed
            [-2, 7] invalid
            [1001,2] invalid
            [1] missing
            [1,2]
            [1,,2] invalid
            [1,2,] invalid
            """)
        #expect(labels.entries.count == 4)
        #expect(labels.matches("save", exact: true).map(\.center) == [Point(13, 14), Point(1000, 0)])
        #expect(labels.matches("save", exact: false).count == 2)
        #expect(labels.matches("sav", exact: true).isEmpty)
        #expect(labels.matches("sav", exact: false).count == 4)
        #expect(labels.matches("?", exact: false).isEmpty)
        #expect(labels.nearest(Point(500, 500)).isEmpty)
        #expect(labels.nearest(Point(13, 14)) == "“SAVE”")
        #expect(Action.scroll(Int.min, at: nil).summary.contains(String(Int.min.magnitude)))
    }
}

@Suite("Local policy")
struct PolicyTests {
    @Test func guideCannotOperateTheDesktop() {
        let p = Point(12, 42)
        let controls: [Action] = [
            .move(p), .open("Notes"), .click(p, count: 1, right: false), .drag(p, Point(40, 50)),
            .scroll(25, at: p), .key("tab"), .type("hello"),
        ]
        for action in controls {
            #expect(action.controlsMac)
            for direct in [true, false] {
                #expect(Policy.decision(action, mode: .guide, direct: direct) == .block)
            }
        }
        let guidance: [Action] = [.mark(Mark(.pointer, at: p)), .answer("Hello"), .ask("Where?"), .clear]
        for action in guidance {
            #expect(!action.controlsMac)
            #expect(Policy.decision(action, mode: .guide, direct: false) == .allow)
        }
    }

    @Test func assistKeepsEditsBehindApproval() {
        let p = Point(1, 2)
        let sensitive: [Action] = [
            .type("hello"), .key("return"), .key("cmd+delete"), .click(p, count: 1, right: false),
            .click(p, count: 2, right: false), .drag(p, Point(6, 8)),
        ]
        for action in sensitive {
            for mode in [Mode.assist, .review] {
                for direct in [true, false] {
                    #expect(Policy.decision(action, mode: mode, direct: direct) == .review)
                }
            }
        }
        let navigation: [Action] = [.open("Notes"), .move(p), .scroll(8, at: nil), .key("cmd+f")]
        for action in navigation {
            #expect(Policy.decision(action, mode: .review, direct: false) == .review)
            #expect(Policy.decision(action, mode: .assist, direct: false) == .allow)
        }
        #expect(Policy.decision(.open("Unknown"), mode: .assist, direct: false) == .review)
    }
}
