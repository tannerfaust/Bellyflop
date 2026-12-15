import Foundation
import Testing

@testable import Flight

@Suite("Planner contract")
struct PlannerTests {
    @Test func decodesActionsAndAnnotations() throws {
        let a = Point(10, 20)
        let b = Point(30, 40)
        let cases: [(String, Action)] = [
            (#"{"action":"answer","text":"Hi"}"#, .answer("Hi")),
            (#"{"action":"ask","text":"Which one?"}"#, .ask("Which one?")),
            (#"{"action":"open","text":"Calculator"}"#, .open("Calculator")),
            (#"{"action":"move","x":10,"y":20}"#, .move(a)),
            (#"{"action":"click","x":10,"y":20}"#, .click(a, count: 1, right: false)),
            (#"{"action":"doubleClick","x":10,"y":20}"#, .click(a, count: 2, right: false)),
            (#"{"action":"rightClick","x":10,"y":20}"#, .click(a, count: 1, right: true)),
            (#"{"action":"drag","x":10,"y":20,"x2":30,"y2":40}"#, .drag(a, b)),
            (#"{"action":"type","text":"Hello, 世界!"}"#, .type("Hello, 世界!")),
            (#"{"action":"key","text":"CMD+A"}"#, .key("cmd+a")),
            (#"{"action":"scroll","amount":-400}"#, .scroll(-400, at: nil)),
            (#"{"action":"scroll","amount":300,"x":10,"y":20}"#, .scroll(300, at: a)),
            (#"{"action":"wait","amount":250}"#, .wait(250)),
            (#"{"action":"pointer","x":10,"y":20,"text":"File"}"#, .mark(Mark(.pointer, at: a, text: "File"))),
            (#"{"action":"circle","x":10,"y":20,"x2":30,"y2":40}"#, .mark(Mark(.circle, at: a, to: b))),
            (#"{"action":"box","x":10,"y":20,"x2":30,"y2":40}"#, .mark(Mark(.box, at: a, to: b))),
            (#"{"action":"line","x":10,"y":20,"x2":30,"y2":40}"#, .mark(Mark(.line, at: a, to: b))),
            (
                ##"{"action":"note","text":"Hi","x":10,"y":20,"color":"#FFAB00","background":"#000000"}"##,
                .mark(Mark(.note, at: a, text: "Hi", color: "#FFAB00", background: "#000000"))
            ),
            (#"{"action":"clear"}"#, .clear),
        ]
        for (json, expected) in cases { #expect(try Planner.decode(json) == expected) }
        let fenced = "```json\n{\"action\":\"answer\",\"text\":\"Click Save\"}\n```"
        #expect(try Planner.decode(fenced) == .answer("Click Save"))
    }

    @Test func rejectsInvalidOrCompoundActions() {
        let invalid = [
            "", "[]", "{}", "click 30, 50", "~~~json\n{}\n~~~",
            #"{"action":"unknown"}"#, #"{"action":"answer","text":" "}"#,
            #"{"action":"open","text":"../fake.app"}"#, #"{"action":"shell","text":"hello"}"#,
            #"{"action":"clear"}{"action":"clear"}"#, #"[{"action":"clear"}]"#,
            #"{"action":"clear","then":{"action":"click","x":0,"y":0}}"#,
            #"{"action":"key","text":"bogus+return"}"#,
            #"{"action":"type","text":"first\nsecond"}"#,
            #"{"action":"click","x":true,"y":20}"#, #"{"action":"click","x":2,"y":"10"}"#,
            #"{"action":"click","x":-1,"y":20}"#, #"{"action":"click","x":20}"#,
            #"{"action":"move","x":2000,"y":10}"#, #"{"action":"rightClick","x":5.9,"y":3}"#,
            #"{"action":"scroll","amount":2300,"y":128}"#, #"{"action":"scroll","amount":99999}"#,
            #"{"action":"drag","x":1,"y":1,"x2":2}"#, #"{"action":"wait","amount":99999}"#,
            #"{"action":"line","x":10,"y":20}"#, #"{"action":"note","x":10,"y":20}"#,
            #"{"action":"clear"}"# + String(repeating: " ", count: 32_768),
        ]
        for json in invalid {
            #expect(throws: FlightError.self) { try Planner.decode(json) }
        }
    }

    @Test func guideSchemaAndContextLimits() throws {
        let scene = Observation(
            app: "Test", pid: 12, displayID: 1, jpeg: Data([3, 5]),
            text: "Raw OCR" + String(repeating: "a", count: 6000) + "trailing-ocr")
        let history =
            ["oldest"] + Array(repeating: "recent", count: 11)
            + [String(repeating: "b", count: 400) + "trailing-history"]
        let request = try Planner.request(
            goal: "Where is Edit?",
            preferences: "Prefer Shortcuts" + String(repeating: "x", count: 1800) + "tail-pref",
            scene: scene, history: history, guide: true, previousError: "missing coordinates")
        let verbs = try actionNames(request)
        #expect(verbs.contains("pointer") && verbs.contains("answer"))
        #expect(
            verbs.allSatisfy {
                ["pointer", "circle", "line", "box", "note", "ask", "answer", "clear"].contains($0)
            })
        #expect(!request.review && request.jpeg == scene.jpeg)
        #expect(request.prompt.contains("recent") && request.prompt.contains("Raw OCR"))
        #expect(request.prompt.contains("missing coordinates") && request.prompt.contains("Where is Edit?"))
        #expect(!request.prompt.contains("oldest"))
        #expect(!request.prompt.contains("trailing-ocr") && !request.prompt.contains("trailing-history"))
        #expect(request.system.contains("Prefer Shortcuts") && !request.system.contains("tail-pref"))
        #expect(!request.system.contains("Raw OCR"))
        let active = try Planner.request(goal: "edit", preferences: "", scene: scene, history: [], guide: false)
        #expect(try actionNames(active).contains("click"))
    }

    private func actionNames(_ request: Request) throws -> [String] {
        let schema = try #require(JSONSerialization.jsonObject(with: request.schema) as? [String: Any])
        let fields = try #require(schema["properties"] as? [String: [String: Any]])
        #expect(schema["additionalProperties"] as? Bool == false)
        return try #require(fields["action"]?["enum"] as? [String])
    }

    @Test func classifierOutputIsConstrained() throws {
        let request = Planner.classification(
            goal: "My task", action: .type("hello"), app: "Editor",
            rules: "Only drafts" + String(repeating: "q", count: 1200) + "tail-policy")
        #expect(request.review && request.jpeg == nil)
        #expect(request.system.contains("Only drafts") && !request.system.contains("tail-policy"))
        #expect(
            request.prompt.contains("Editor") && request.prompt.contains("hello")
                && request.prompt.contains("My task"))
        #expect(try Planner.verdict(#"{"verdict":"review"}"#) == .review)
        #expect(try Planner.verdict(#"{"verdict":"allow"}"#) == .allow)
        #expect(try Planner.verdict(#"{"verdict":"block"}"#) == .block)
        for raw in [
            "allow", #"{"verdict":"maybe"}"#, #"{"verdict":"allow","action":"clear"}"#,
            #"{"verdict":true}"#, #"["allow"]"#, #"{"action":"allow"}"#,
        ] {
            #expect(throws: Error.self) { try Planner.verdict(raw) }
        }
    }

    @Test func contradictoryVerdictsAreRejectedRegardlessOfOrder() throws {
        #expect(try Planner.verdict(" { \"verdict\" : \"allow\" }\n") == .allow)
        for json in [
            #"{"verdict":"allow","verdict":"block"}"#,
            #"{"verdict":"block","verdict":"allow"}"#,
        ] {
            #expect(throws: Error.self) { try Planner.verdict(json) }
        }
    }
}
