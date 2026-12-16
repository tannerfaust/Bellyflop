import Flight
import Foundation
import Providers

enum Connection: String, Codable, CaseIterable, Identifiable {
    case managed = "Built-in Ollama"
    case ollama = "Existing Ollama"
    case studio = "LM Studio"
    case openAI = "OpenAI"
    case anthropic = "Anthropic"
    case compatible = "OpenAI compatible"

    var id: Self { self }
    var canChooseReasoning: Bool { self == .compatible || self == .studio }
    var kind: ProviderKind {
        switch self {
        case .managed, .ollama: .ollama
        case .anthropic: .anthropic
        default: .openAI
        }
    }
}

struct Route: Equatable, Codable, Sendable {
    var connection: Connection = .managed
    var url = "http://127.0.0.1:21438"
    var model = "qwen3.5:2b"
    // Routes saved before the reasoning picker have no value for this key.
    private var savedReasoning: Reasoning?
    var reasoning: Reasoning {
        get { connection.canChooseReasoning ? savedReasoning ?? .automatic : .automatic }
        set { savedReasoning = newValue == .automatic ? nil : newValue }
    }

    init(_ connection: Connection = .managed) {
        self.connection = connection
        switch connection {
        case .managed: break
        case .ollama: url = connection.kind.defaultURL
        case .studio:
            url = "http://127.0.0.1:1234/v1"
            model = ""
        case .openAI:
            url = connection.kind.defaultURL
            model = "gpt-6-luna"
        case .anthropic:
            url = connection.kind.defaultURL
            model = ""
        case .compatible:
            url = ""
            model = ""
        }
    }

    var remote: Bool { (try? ModelClient(kind: connection.kind, baseURL: url).isLoopback) != true }
    var host: String {
        (try? ModelClient(kind: connection.kind, baseURL: url).displayHost) ?? "Invalid address"
    }
    var canStoreKey: Bool { connection.kind != .ollama }
    var title: String { model.isEmpty ? connection.rawValue : model }

    @MainActor private func checkOrigin() throws {
        if connection == .managed, url != Runtime.base {
            throw FlightError.message("Invalid local runtime address.")
        }
    }

    @MainActor func validatedModelID() throws -> String {
        try checkOrigin()
        return try ModelClient(kind: connection.kind, baseURL: url).validatedModelID(model)
    }

    @MainActor func client(_ runtime: Runtime) async throws -> ModelClient {
        try checkOrigin()
        if connection == .managed { try await runtime.start() }
        try Task.checkCancellation()
        let key = canStoreKey ? try ModelKeychain.read(kind: connection.kind, baseURL: url) : nil
        if remote && key == nil && [.openAI, .anthropic].contains(connection) {
            throw FlightError.message("Save the API key for this server in Models first.")
        }
        return try ModelClient(kind: connection.kind, baseURL: url, key: key, reasoning: reasoning)
    }

    /// Test and live requests share the same provider options and token limits.
    @MainActor func predict(_ request: Request, runtime: Runtime) async throws -> ModelReply {
        let model = try validatedModelID()
        let client = try await client(runtime)
        return try await client.complete(
            model: model, system: request.system, prompt: request.prompt,
            jpeg: request.jpeg, schema: request.schema, maxTokens: request.outputLimit)
    }
}

extension Request {
    var outputLimit: Int { review ? 512 : 2048 }
}

enum Shortcut: String, Codable, CaseIterable {
    case controlOption = "⌃⌥ Space"
    case commandShift = "⇧⌘ Space"
    case controlShift = "⌃⇧ Space"
    case control = "⌃ Space"
    case optionB = "⌥ B"
    case controlOptionB = "⌃⌥ B"
}
enum DockPoint: String, CaseIterable, Codable { case left, center, right }

enum LiveEngine: String, Codable, CaseIterable {
    case local = "On this Mac"
    case google = "Gemini Live"
}

struct Preferences: Codable, Equatable {
    private var savedLiveEngine: LiveEngine?
    private var savedSpeak: Bool?
    private var savedWatch: Bool?
    var liveWatch: Bool {
        get { mode == .guide && (savedWatch ?? false) }
        set { savedWatch = newValue }
    }
    var liveEngine: LiveEngine {
        get { savedLiveEngine ?? (LiveAssets.supported ? .local : .google) }
        set { savedLiveEngine = newValue }
    }
    var liveAudioReplies: Bool {
        get { savedSpeak ?? false }
        set { savedSpeak = newValue }
    }
    var liveSettings: Settings {
        var s = settings
        s.sight = .vision
        s.destination = s.classifierHost
        if s.mode == .assist { s.mode = .review }
        return s
    }
    var planner = Route()
    var classifier = Route()
    var useClassifier = false
    var rules = ""
    var mode = Mode.review
    var pace = Pace.balanced
    var sight = Sight.off
    var instructions = ""
    var locale = Locale.current.identifier
    var speechModel: URL?
    private var savedVoiceGuide: Bool?
    var voiceGuide: Bool {
        get { savedVoiceGuide ?? false }
        set { savedVoiceGuide = newValue }
    }
    var canSampleSpeech: Bool {
        voiceGuide && mode == .guide && sight != .off && planner.connection == .managed
            && (!useClassifier || classifier.connection == .managed) && destinations.isEmpty
    }
    private var savedPreviews: Bool?
    var whisperPreviews: Bool {
        get { savedPreviews ?? (speechModel == nil) }
        set { savedPreviews = newValue }
    }
    private var savedEngine: SpeechEngine?
    var voiceEngine: SpeechEngine {
        get { savedEngine ?? .apple }
        set { savedEngine = newValue }
    }
    var shortcut = Shortcut.controlOption
    var dock = DockPoint.center
    var keepFocus = true
    var early = true
    var maxSteps = 12
    var maxCalls = 40

    static func load() -> Self {
        guard let data = UserDefaults.standard.data(forKey: "preferences.v1"),
            let value = try? JSONDecoder().decode(Self.self, from: data)
        else { return Self() }
        return value
    }
    var persistable: Preferences {
        var copy = self
        // Text fields publish each keystroke, including incomplete URLs.
        for key in [\Self.planner, \Self.classifier] {
            let route = self[keyPath: key]
            if (try? ModelClient(kind: route.connection.kind, baseURL: route.url)) == nil {
                copy[keyPath: key].url = ""
            }
        }
        return copy
    }
    func save() {
        UserDefaults.standard.set(try? JSONEncoder().encode(persistable), forKey: "preferences.v1")
    }
    var destinations: [String] {
        (useClassifier ? [planner, classifier] : [planner]).filter(\.remote).map(\.host)
    }
    var settings: Settings {
        var s = Settings()
        s.mode = mode
        s.pace = pace
        s.sight = sight
        s.classifier = useClassifier
        s.rules = rules
        s.preferences = instructions
        s.maxSteps = maxSteps
        s.maxCalls = maxCalls
        s.destination = planner.remote ? planner.host : nil
        s.classifierSharing = useClassifier && classifier.remote ? .remote(classifier.host) : .local
        return s
    }
}

/// Planner and classifier share one model list, even across changes of account.
@MainActor final class ModelChecks {
    struct Check {
        let route: Route
        fileprivate let generation: Int
    }

    private var generation = 0

    func invalidate() { generation &+= 1 }

    func begin(_ route: Route, refreshing: Bool = true) -> Check {
        if refreshing { invalidate() }
        return Check(route: route, generation: generation)
    }

    func accepts(_ check: Check, for route: Route) -> Bool {
        !Task.isCancelled && check.generation == generation && check.route == route
    }
}

@MainActor final class Inference: Reasoner {
    let modelChecks = ModelChecks()
    let runtime: Runtime
    init(runtime: Runtime = Runtime()) { self.runtime = runtime }
    var config = Preferences()
    var needsSetup: (Route) -> Bool = { (try? $0.validatedModelID()) == nil }
    static let classifierSetup = "Action checks need a model."
    static let plannerSetup = "Choose a model in Settings → Models."

    func validate(review: Bool) throws {
        if needsSetup(review ? config.classifier : config.planner) {
            throw FlightError.message(review ? Self.classifierSetup : Self.plannerSetup)
        }
    }

    func predict(_ request: Request) async throws -> Reply {
        let route = request.review ? config.classifier : config.planner
        let result = try await route.predict(request, runtime: runtime)
        return Reply(result.text, tokens: result.inputTokens + result.outputTokens)
    }
}

@MainActor extension AppModel {
    /// A new key can select another account without changing the provider URL.
    func changeModelKey(_ write: () throws -> Void) rethrows {
        try write()
        inference.modelChecks.invalidate()
        modelsRoute = nil
        modelList.removeAll()
        keepDraftForSettings()
        resetSession()
    }
}
