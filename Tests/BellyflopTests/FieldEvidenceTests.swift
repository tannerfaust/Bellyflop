import Flight
import Testing

@testable import Bellyflop
@testable import FieldSupport

/// Synthetic observations only, independent of the microphone and the display.
struct FieldEvidenceTests {
    @Test func eachTurnHasADistinctCard() throws {
        let initial = FieldCard.initial
        let spoken = try #require(initial.next)
        let typed = try #require(spoken.next)
        #expect([initial, spoken, typed].map(\.rawValue) == ["61", "83", "27"])
        #expect(typed.next == nil)
        #expect(FieldCard.controls.next == nil)
    }

    @Test func acceptsOnlyOneFinishedAnswerForTheCurrentCard() {
        let speech = FieldEvidence.afterSpeech
        let followUp = FieldEvidence.whileMuted
        #expect(speech.matches(" 83.\n", finals: 1, answered: true, working: false))
        for text in ["183", "83.1", "83?", "61 or 83", "-83", "83 27", ""] {
            #expect(!speech.matches(text, finals: 1, answered: true, working: false))
        }
        #expect(!speech.matches("83", finals: 0, answered: true, working: false))
        #expect(!speech.matches("83", finals: 1, answered: true, working: true))
        #expect(!speech.matches("83", finals: 2, answered: true, working: false))
        #expect(!followUp.matches("83", finals: 2, answered: true, working: false))
        #expect(!followUp.matches("27", finals: 1, answered: true, working: false))
        #expect(followUp.matches("27", finals: 2, answered: true, working: false))
    }

    @Test func aClarificationCannotStandInForAnAnswer() {
        let question = LiveResult(heard: "Number?", action: .ask("27"))
        let answer = LiveResult(heard: "Number?", action: .answer("27"))
        let followUp = FieldEvidence.whileMuted
        #expect(!followUp.matches("27", finals: 2, answered: question.isAnswer, working: false))
        #expect(followUp.matches("27", finals: 2, answered: answer.isAnswer, working: false))
    }

    @Test func silentReportMustPutTheNumbersInOrder() {
        #expect(FieldEvidence.identifiedChange("The number changed from 61 to 83."))
        #expect(FieldEvidence.identifiedChange("61 → 83"))
        for text in [
            "83", "183", "83 to 61", "61, 83, or 27", "", "61 83", "61 or 83",
            "It did not change from 61 to 83.", "61 to 83?",
        ] {
            #expect(!FieldEvidence.identifiedChange(text))
        }
    }

    @Test func spokenEditRequiresTheLiteralTestRequest() {
        let action = Action.type("hello")
        #expect(FieldEvidence.canReview(action, heard: "Type the word “hello”."))
        #expect(!FieldEvidence.canReview(action, heard: "Do not type the word hello."))
        #expect(!FieldEvidence.canReview(action, heard: "Type the word hello and send it."))
        #expect(!FieldEvidence.canReview(action, heard: "hello"))
        #expect(!FieldEvidence.canReview(.type("Hello"), heard: "Type the word hello."))
        #expect(!FieldEvidence.canReview(.type("hello\n"), heard: "Type the word hello."))
        #expect(!FieldEvidence.canReview(.key("return"), heard: "Type the word hello."))
    }
}
