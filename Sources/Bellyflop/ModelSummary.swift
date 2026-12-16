import Providers

/// A description of the user's selection. Opening Start must never launch a
/// server, look up credentials or send a test request.
struct ModelSummary: Equatable {
    let name: String
    let detail: String

    @MainActor
    static func route(_ route: Route, installed: Bool, models: [String]? = nil) -> Self {
        if route.connection == .managed {
            guard route.url == Runtime.base else {
                return Self(name: "Local model", detail: "Check the address in Models")
            }
            let id = try? route.validatedModelID()
            let name = id ?? "Choose a model"
            guard let id, installed, models?.contains(id) != false else {
                return Self(name: name, detail: "Set up on this Mac · No API key")
            }
            let state = models == nil ? "Selected" : "Installed"
            return Self(name: name, detail: "\(state) on this Mac · No API key")
        }

        let name = route.title
        guard let client = try? ModelClient(kind: route.connection.kind, baseURL: route.url) else {
            return Self(name: route.connection.rawValue, detail: "Check the address in Models")
        }
        if client.isLoopback {
            return Self(
                name: name,
                detail: route.canStoreKey
                    ? "Local server · May forward requests or need a key"
                    : "Local server · May forward requests")
        }
        let key: String
        switch route.connection {
        case .openAI, .anthropic: key = "API key required"
        default: key = "Check server key requirements"
        }
        return Self(name: name, detail: "\(client.displayHost) · \(key)")
    }

    static func voice(_ preferences: Preferences, installed: Bool, helper: Bool) -> Self {
        if preferences.voiceEngine == .apple {
            return Self(name: "Apple Speech", detail: "On-device recognition · No API key")
        }
        let custom = preferences.speechModel != nil
        let name = custom ? "Custom Whisper model" : "Whisper Base"
        guard helper else { return Self(name: name, detail: "Set up whisper.cpp in Controls") }
        if custom { return Self(name: name, detail: "Selected on this Mac · No API key") }
        return Self(
            name: name,
            detail: installed
                ? "Installed on this Mac · No API key" : "Install in Controls · No API key")
    }

    static func live(_ engine: LiveEngine, installed: Bool) -> Self {
        switch engine {
        case .local:
            Self(
                name: "Gemma 4 E2B",
                detail: installed
                    ? "Installed on this Mac · No API key" : "Set up on this Mac · No API key")
        case .google:
            Self(name: "Gemini Live", detail: "Google · API key required")
        }
    }
}
