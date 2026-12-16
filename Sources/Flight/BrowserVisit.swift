import Foundation

/// An explicit browser and one HTTPS home page. Only the user's command
/// parser can construct this action. Planner and screen text cannot supply URLs.
public struct BrowserVisit: Equatable, Sendable {
    public enum Browser: String, Sendable {
        case safari = "Safari"
        case chrome = "Google Chrome"
        case firefox = "Firefox"
        case edge = "Microsoft Edge"
        case brave = "Brave Browser"

        fileprivate init?(_ name: String) {
            switch name {
            case "safari", "apple safari": self = .safari
            case "chrome", "google chrome": self = .chrome
            case "firefox", "mozilla firefox": self = .firefox
            case "edge", "microsoft edge": self = .edge
            case "brave", "brave browser": self = .brave
            default: return nil
            }
        }
    }

    public let browser: Browser
    public let url: URL

    private static let sites = [
        "youtube": "www.youtube.com", "you tube": "www.youtube.com", "google": "www.google.com",
        "google maps": "maps.google.com", "gmail": "mail.google.com", "github": "github.com",
        "git hub": "github.com", "wikipedia": "www.wikipedia.org", "reddit": "www.reddit.com",
        "spotify": "open.spotify.com", "netflix": "www.netflix.com",
    ]

    private init?(browser: String, site: String) {
        guard let browser = Browser(browser) else { return nil }
        let host: String
        if let known = Self.sites[site] {
            host = known
        } else {
            var domain = site
            if domain.hasPrefix("https://") { domain.removeFirst(8) }
            if domain.hasSuffix("/") { domain.removeLast() }
            host = domain
        }
        guard host.utf8.count <= 253,
            host.wholeMatch(
                of:
                    #/(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+(?:com|net|org|edu|gov|io|co|uk|de|fr|ca|au|ai|dev)/#
            ) != nil,
            let url = URL(string: "https://\(host)/"), url.host == host
        else { return nil }
        self.browser = browser
        self.url = url
    }

    private static func phrase(_ text: String) -> String? {
        guard text.utf8.prefix(321).count <= 320, !text.contains(where: \.isNewline) else { return nil }
        var words = text.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
        if let last = words.last, ".?!".contains(last) { words.removeLast() }
        for suffix in [", please", " please"] where words.hasSuffix(suffix) {
            words.removeLast(suffix.count)
            break
        }
        return words
    }

    static func parse(_ text: String) -> Self? {
        guard let phrase = phrase(text) else { return nil }
        // Consume the entire request. A condition or another step must
        // never become an unconditional navigation.
        if let match = phrase.wholeMatch(
            of:
                #/(?:open|launch|start) (.+?)(?:,? (?:and then|and|then|&)|[,.]) (?:open |visit |go to |navigate to |load |take me to )?(.+?)(?: there| in there| in it)?/#
        ), let visit = Self(browser: String(match.1), site: String(match.2)) {
            return visit
        }
        if let match = phrase.wholeMatch(
            of: #/(?:open|visit|go to|take me to|navigate to) (.+) (?:in|on|using|with) ([a-z]+(?: [a-z]+)?)/#
        ) {
            return Self(browser: String(match.2), site: String(match.1))
        }
        return nil
    }

    /// Resolve "there" against a completed browser action, never a screen label
    /// or an unconfirmed model proposal. Apply the current control policy to each visit.
    public static func followUp(_ text: String, after previous: String) -> String? {
        guard !previous.isEmpty, let words = phrase(Command.instruction(text)),
            let match = words.wholeMatch(
                of:
                    #/(?:now |and then |then |and )?(?:open |visit |go to |take me to |load )?(.+?) (?:there|in it|in there|instead)/#
            )
        else { return nil }
        let browser: String
        switch Command.parse(previous) {
        case .act(.visit(let last)): browser = last.browser.rawValue.lowercased()
        case .act(.open(let name)): browser = name.lowercased()
        default: return nil
        }
        guard let visit = Self(browser: browser, site: String(match.1)) else { return nil }
        return "Open \(visit.url.absoluteString) in \(visit.browser.rawValue)"
    }
}
