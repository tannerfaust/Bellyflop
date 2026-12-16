import Foundation

/// An explicit browser and one HTTPS destination. Only the user's command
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
        guard let browser = Browser(browser.lowercased()) else { return nil }
        let host: String
        var path = "/"
        if let known = Self.sites[site.lowercased()] {
            host = known
        } else {
            var domain = site
            if domain.lowercased().hasPrefix("https://") {
                domain.removeFirst(8)
                if let slash = domain.firstIndex(of: "/") {
                    path = String(domain[slash...])
                    domain = String(domain[..<slash])
                    guard !path.contains("//"),
                        path.split(separator: "/").allSatisfy({
                            $0.wholeMatch(of: #/[A-Za-z0-9_~-][A-Za-z0-9._~-]*/#) != nil
                        })
                    else { return nil }
                }
            }
            if domain.hasSuffix("/") { domain.removeLast() }
            host = domain.lowercased()
        }
        guard host.utf8.count <= 253,
            host.wholeMatch(
                of:
                    #/(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,63}/#
            ) != nil,
            let suffix = host.split(separator: ".").last,
            !["local", "localhost", "internal", "invalid", "home", "test", "onion", "arpa", "lan"].contains(
                suffix),
            let url = URL(string: "https://\(host)\(path)"), url.host == host
        else { return nil }
        self.browser = browser
        self.url = url
    }

    private static func phrase(_ text: String) -> String? {
        guard text.utf8.prefix(321).count <= 320, !text.contains(where: \.isNewline) else { return nil }
        var words = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        if let last = words.last, ".?!".contains(last) { words.removeLast() }
        for suffix in [", please", " please"] where words.lowercased().hasSuffix(suffix) {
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
                #/(?i)(?:open|launch|start) (.+?)(?:,? (?:and then|and|then|&)|[,.]) (?:open |visit |go to |navigate to |load |take me to )?(.+?)(?: there| in there| in it)?/#
        ), let visit = Self(browser: String(match.1), site: String(match.2)) {
            return visit
        }
        if let match = phrase.wholeMatch(
            of:
                #/(?i)(?:open|visit|go to|take me to|navigate to) (.+) (?:in|on|using|with) ([a-z]+(?: [a-z]+)?)/#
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
                    #/(?i)(?:now |and then |then |and )?(?:open |visit |go to |take me to |load )?(.+?) (?:there|in it|in there|instead)/#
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
