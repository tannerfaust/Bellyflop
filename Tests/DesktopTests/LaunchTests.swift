import AppKit
import Flight
import Testing

@testable import Desktop

struct LaunchTests {
    @Test func websiteUsesTheExactSafariBundle() throws {
        let app = try AppTarget.browser(.safari)
        #expect(Bundle(url: app)?.bundleIdentifier == "com.apple.Safari")
    }

    @Test(arguments: [
        "Open Safari", "Open Safari.", "Please open the Safari browser.", "Open Safari please",
        "Can you open Safari?", "Open Safari on my Mac.",
    ])
    func safari(_ request: String) throws {
        guard case .act(.open(let name)) = Command.parse(request) else {
            Issue.record("Expected a local launch for \(request)")
            return
        }
        let app = try AppTarget.application(named: name)
        #expect(Bundle(url: app)?.bundleIdentifier == "com.apple.Safari")
    }

    @Test(arguments: ["Type hello", "Please type hello", "Can you type hello?", "Type: hello"])
    func typing(_ request: String) {
        #expect(Command.parse(request) == .act(.type("hello")))
    }
}
