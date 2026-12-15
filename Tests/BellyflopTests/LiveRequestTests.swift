import Testing

@testable import Bellyflop

@Suite struct LiveRequestTests {
    @Test func rejectProposalsUntilEveryTypedRedirectHasBeenSent() {
        var request = LiveRequest()
        _ = request.appendSpeech("Request A")
        request.enqueue("Request B")
        request.enqueue("Request B")
        #expect(request.beginWait("late A") == false)
        request.sent()
        #expect(request.beginWait("still A") == false)
        request.sent()
        #expect(request.evidence == .goal("Request B"))
        #expect(request.beginWait("new") == true)
        #expect(request.beginWait("duplicate") == false)
    }

    @Test func aWaitingProposalCannotBorrowTheNextTranscript() {
        var request = LiveRequest()
        #expect(request.beginWait("A") == true)
        #expect(request.evidence == .awaitingTranscript)
        #expect(request.finishTurn() == "A")
        #expect(request.finishTurn() == nil)
        _ = request.appendSpeech("B")
        #expect(request.waitingID == nil && request.evidence == .goal("B"))
        #expect(request.beginWait("new") == true)
        request.clearWait()
        #expect(request.finishTurn() == nil)
    }

    @Test func keepCompleteSpeechSeparateFromCaptions() {
        var request = LiveRequest()
        let prefix = String(repeating: "я", count: 3999)
        _ = request.appendSpeech(prefix)
        let caption = request.appendSpeech("AB")
        #expect(caption.count == 2000 && caption.hasSuffix("AB"))
        #expect(request.evidence == .goal(prefix + "AB"))
        _ = request.appendSpeech("C")
        #expect(request.evidence == .unavailable)
        #expect(request.beginWait("overflow") == false)
        _ = request.finishTurn()
        #expect(request.evidence == .awaitingTranscript)
    }

    @Test(arguments: [true, false])
    func aTurnBoundaryDuringATypedSendCannotAuthorizeLateSpeech(_ speechFirst: Bool) {
        var request = LiveRequest()
        request.enqueue("Open the second document")
        _ = request.finishTurn()
        #expect(request.sendingText)
        if speechFirst { _ = request.appendSpeech("Open the first document") }
        request.sent()
        #expect(!request.sendingText)
        if !speechFirst { _ = request.appendSpeech("Open the first document") }
        #expect(request.evidence == .unavailable)
        #expect(request.beginWait("out-of-order") == false)
        _ = request.finishTurn()
        _ = request.appendSpeech("Fresh request")
        #expect(request.evidence == .goal("Fresh request"))
        #expect(request.beginWait("fresh") == true)
    }

    @Test func delayedSpeechCannotChangeATypedGoalOrReviveAnEndedTurn() {
        var request = LiveRequest()
        request.enqueue("Request B")
        request.sent()
        #expect(request.appendSpeech("Earlier audio") == "Earlier audio")
        #expect(request.evidence == .unavailable)
        request.enqueue("Request C")
        _ = request.finishTurn()
        request.sent()
        #expect(request.evidence == .unavailable)
        request.enqueue("Request D")
        request.sent()
        #expect(request.evidence == .goal("Request D"))
    }
}
