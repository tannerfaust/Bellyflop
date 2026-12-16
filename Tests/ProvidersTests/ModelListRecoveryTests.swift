import Foundation
import Testing

@testable import Providers

struct ModelListRecoveryTests {
    @Test(arguments: [404, 405, 501])
    func onlyListFailuresSuggestEnteringAKnownModelID(_ status: Int) {
        let failure = ProviderError.status(status)
        let hint = failure.forModelList.localizedDescription
        #expect(hint.contains("HTTP \(status)"))
        #expect(
            hint.contains("base URL") && hint.contains("model ID") && hint.contains("Test model is optional"))
        #expect(!failure.localizedDescription.contains("Test model"))
    }

    @Test(arguments: [301, 400, 401, 403, 408, 413, 422, 429, 500, 502, 503])
    func otherListErrorsKeepTheirOriginalGuidance(_ status: Int) {
        let error = ProviderError.status(status)
        #expect(error.forModelList == error)
    }
}
