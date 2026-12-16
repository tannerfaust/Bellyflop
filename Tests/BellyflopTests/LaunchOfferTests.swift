import Flight
import Testing

@testable import Bellyflop

@MainActor struct LaunchOfferTests {
    @Test func acceptanceProtectsTheEditedTitleAcrossAccountChanges() async throws {
        let app = AppModel(preview: true)
        app.editDraft("Bring up Safari")
        await app.previewTask?.value
        let offer = try #require(app.offeredEdit)
        app.applyEdit(offer)
        let undo = try #require(app.offeredEdit)
        #expect(undo.undo && undo.starter == nil)
        #expect(app.canSubmitDraft)
        app.changeModelKey({})
        app.applyEdit(undo)
        #expect(app.draft == offer.text)
        app.editDraft("OpenBright")
        for text in [
            "Open Bright!", "Could you launch Bright?", "Open Find", "Launch Bright on my Mac", "!Open Search",
            "Ópen Find", "...   Open Find?",
        ] {
            app.editDraft(text)
            #expect(app.needsExactTitle && !app.canSubmitDraft)
            app.applyEdit(offer)
            #expect(app.draft == text)
        }
        app.editDraft("Launch “Bright!”")
        #expect(app.canSubmitDraft)
        for input in ["Find on page", "Press command F", "Help", "Stop"] {
            app.editDraft(input)
            #expect(app.canSubmitDraft)
        }
        app.editDraft("")
        app.editDraft("Open Find")
        #expect(app.canSubmitDraft)
        #expect(Command.parse(app.draft) == .act(.key("cmd+f")))
    }

    @Test func nestedUndoRetainsThePreviousTitleRule() async throws {
        let app = AppModel(preview: true)
        app.editDraft("Bring up Safari")
        await app.previewTask?.value
        app.applyEdit(try #require(app.offeredEdit))
        let next = "Switch to Preview"
        app.editDraft(next)
        await app.previewTask?.value
        app.applyEdit(try #require(app.offeredEdit))
        app.applyEdit(try #require(app.offeredEdit))
        #expect(app.draft == next && app.preparingLaunch)
        app.editDraft("Open Bright!")
        #expect(!app.canSubmitDraft)
    }

    @Test func bindingDuringNativeUndoRetainsOnlyTheClearedLaunchRule() async throws {
        let app = AppModel(preview: true)
        app.editField("Bring up Safari")
        await app.previewTask?.value
        app.applyEdit(try #require(app.offeredEdit))
        app.editField("Launch Calendar!")
        app.editField("")
        app.editField("Launch Calendar!", restoring: true)
        #expect(app.needsExactTitle && !app.canSubmitDraft)
        app.editField("")
        app.editField("Open Notes")
        app.editField("Open Search", restoring: true)
        #expect(!app.preparingLaunch && app.canSubmitDraft)
    }

    @Test func undoRestoresTheOriginalRequestAndInvalidatesTheButton() async throws {
        let app = AppModel(preview: true)
        let input = "  Please switch to Safari  "
        app.editDraft(input)
        await app.previewTask?.value
        let offer = try #require(app.offeredEdit)
        app.applyEdit(offer)
        app.applyEdit(try #require(app.offeredEdit))
        app.applyEdit(offer)
        #expect(app.draft == input && !app.preparingLaunch)
    }
}
