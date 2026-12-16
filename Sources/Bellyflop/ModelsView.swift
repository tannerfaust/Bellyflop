import Flight
import Providers
import SwiftUI

struct ModelsView: View {
    @Bindable var app: AppModel
    @Binding var classifier: Bool

    var body: some View {
        Heading(
            "Models", "Run a model here or connect a server. Changing providers or keys clears the session.")
        Picker("", selection: $classifier) {
            Text("Planner").tag(false)
            Text("Classifier").tag(true)
        }.labelsHidden().pickerStyle(.segmented)
        if classifier {
            Toggle("Check proposed actions with another model", isOn: $app.preferences.useClassifier)
            caption(
                "The classifier sees the goal, app name and proposed action. Full Access skips review requests. Blocks and local checks always apply."
            )
        }
        if !classifier || app.preferences.useClassifier {
            RouteForm(
                app: app, classifier: classifier,
                route: classifier ? $app.preferences.classifier : $app.preferences.planner
            )
            .id(classifier)
            if classifier {
                Editor(
                    title: "Classifier instructions", hint: "Ask me before opening a browser.",
                    text: $app.preferences.rules)
            }
        }
    }
}

private struct RouteForm: View {
    @Bindable var app: AppModel
    let classifier: Bool
    @Binding var route: Route
    @State private var secret = ""
    @State private var message = ""
    @State private var removal: Route?
    @State private var completedRemoval: String?
    @State private var test: Task<Void, Never>?
    private var testing: Bool { test != nil }
    private var checks: ModelChecks { app.inference.modelChecks }
    private var managed: Bool { route.connection == .managed }
    private var names: [String] {
        guard app.modelsRoute?.url == route.url, app.modelsRoute?.connection == route.connection else {
            return []
        }
        return app.modelList
    }
    private var available: Bool {
        guard let id = try? route.validatedModelID() else { return false }
        return app.listedModels(for: route)?.contains(id) == true
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Row("Provider") {
                Picker("", selection: Binding(get: { route.connection }, set: { route = Route($0) })) {
                    ForEach(Connection.allCases) { Text($0.rawValue).tag($0) }
                }.labelsHidden().frame(width: 218)
            }
            if !managed {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Base URL").fontWeight(.medium)
                    TextField("https://example.com/v1", text: $route.url)
                        .disabled([.openAI, .anthropic].contains(route.connection))
                }
            }
            if route.canStoreKey {
                HStack {
                    SecureField("API key for this address", text: $secret)
                    Button("Save key") { saveKey() }.disabled(secret.isEmpty)
                    Button("Remove") { removeKey() }
                }
                caption(
                    secret.isEmpty
                        ? "Keys live in macOS Keychain, scoped to the provider and base URL."
                        : "Save the edited key or clear the field before refreshing or testing.")
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Model ID").fontWeight(.medium)
                HStack {
                    TextField("Enter a model ID", text: $route.model)
                    if !names.isEmpty {
                        Menu("Available") {
                            ForEach(names, id: \.self) { name in Button(name) { route.model = name } }
                        }.frame(width: 118)
                    }
                    Button("Refresh") { connect(infer: false) }
                        .disabled(!secret.isEmpty || (managed && !app.installed))
                }
            }
            if route.connection.canChooseReasoning {
                VStack(alignment: .leading, spacing: 6) {
                    Row("Reasoning") {
                        Picker("Reasoning", selection: $route.reasoning) {
                            Text("Automatic").tag(Reasoning.automatic)
                            Text("Disabled").tag(Reasoning.disabled)
                            Text("Server default").tag(Reasoning.serverDefault)
                        }.labelsHidden().frame(width: 218)
                    }
                    switch route.reasoning {
                    case .automatic:
                        caption("Ask local Qwen3 models to skip extra reasoning for faster replies.")
                    case .disabled:
                        caption(
                            "Ask for a direct reply. If your server rejects this setting, choose Server default."
                        )
                    case .serverDefault:
                        caption("Let the server decide. If replies take too long or end early, try Disabled.")
                    }
                }
            }
            if route.connection.kind == .ollama {
                HStack {
                    Button("Qwen3.5 · 2B") { route.model = "qwen3.5:2b" }.buttonStyle(InlineAction())
                    Button("Qwen3.5 · 4B") { route.model = "qwen3.5:4b" }.buttonStyle(InlineAction())
                    Spacer()
                    Link("Model library ↗", destination: URL(string: "https://ollama.com/library")!)
                        .buttonStyle(.link)
                }.font(.callout)
                if available {
                    HStack {
                        Label(
                            managed ? "Installed on this Mac" : "Available on this server",
                            systemImage: "checkmark.circle.fill"
                        )
                        .font(.callout).foregroundStyle(.secondary)
                        Spacer()
                        if managed && names.contains(route.model) {
                            Button("Remove model…") { removal = route }.buttonStyle(InlineAction()).font(
                                .callout)
                        }
                    }
                }
                caption(
                    managed
                        ? "Private Ollama server on this Mac. The first install downloads a verified runtime (~194 MB) and model weights. Qwen3.5 2B needs about 3.1 GB. Models have separate licenses."
                        : "Install any local Ollama tag on your server. Cloud model tags are disabled.")
            }
        }
        .alert(
            "Remove this model?",
            isPresented: Binding(
                get: { removal != nil }, set: { if !$0 { removal = nil } }
            ), presenting: removal
        ) { value in
            Button("Cancel", role: .cancel) {}
            Button("Remove", role: .destructive) { remove(value) }
        } message: { value in
            Text(
                "Remove \(value.model) from Bellyflop’s local server. Any planner or classifier using it will need another model or a fresh download."
            )
        }
        .disabled(app.pulling || testing)
        .textFieldStyle(.roundedBorder)
        HStack(spacing: 12) {
            if app.pulling {
                ProgressView(value: app.pullFraction)
                Button("Cancel") { app.cancelModelInstall() }
            } else if testing {
                ProgressView().controlSize(.small)
                Button("Cancel") { cancelTest() }
            } else {
                if route.connection.kind == .ollama {
                    Button(available ? "Check for updates" : "Install model") {
                        app.install(route)
                    }
                    .buttonStyle(Primary(compact: true)).disabled(route.model.isEmpty)
                }
                Button("Test model") { connect(infer: true) }
                    .disabled(!secret.isEmpty || route.model.isEmpty || (managed && !app.installed))
                if managed {
                    Spacer()
                    Button("Show files") { NSWorkspace.shared.open(Runtime.directory) }.disabled(!app.installed)
                }
            }
        }
        if !message.isEmpty && !app.pulling { Text(message).font(.callout).textSelection(.enabled) }
        if !app.modelStatus.isEmpty && (app.pulling || (message.isEmpty && route.connection.kind == .ollama)) {
            Text(app.modelStatus).font(.callout).lineLimit(3)
        }
        Divider()
        if managed {
            caption("No hosted fallback. Downloaded models run with Ollama cloud features disabled.")
        } else {
            caption(
                "Test sends a sample question without screen content. Check that you trust this server and its upstream providers. A local proxy can forward data."
            )
        }
        Color.clear.frame(height: 1)
            .task(id: route.connection) {
                guard !Task.isCancelled, managed, app.installed, !app.pulling, !app.previewing, !testing
                else { return }
                let check = checks.begin(route)
                guard let client = try? await check.route.client(app.inference.runtime),
                    let models = try? await client.models(), checks.accepts(check, for: route)
                else { return }
                app.updateModels(models, for: check.route)
            }
            .onChange(of: route) { old, new in
                cancelTest()
                if old.url != new.url || old.connection != new.connection { secret = "" }
                message = ""
                if !app.pulling { app.modelStatus = "" }
            }
            .onChange(of: app.pulling) { _, _ in message = "" }
            .onDisappear {
                cancelTest()
                secret = ""
            }
    }

    private func cancelTest() {
        guard let test else { return }
        test.cancel()
        self.test = nil
        message = completedRemoval ?? "Cancelled."
        completedRemoval = nil
    }

    private func run(
        _ routeSnapshot: Route, refreshing: Bool = true,
        operation: @escaping @MainActor (ModelChecks.Check) async throws -> (message: String, models: [String]?)
    ) {
        test?.cancel()
        completedRemoval = nil
        var check = checks.begin(routeSnapshot, refreshing: refreshing)
        test = Task {
            defer {
                // A cancelled task may finish after the user starts a new check.
                if !Task.isCancelled {
                    test = nil
                    completedRemoval = nil
                    if !checks.accepts(check, for: route) { message = "" }
                }
            }
            guard checks.accepts(check, for: route) else { return }
            let result: (message: String, models: [String]?)
            do {
                result = try await operation(check)
                // A successful managed Test is newer than any pending discovery.
                if !refreshing, managed, checks.accepts(check, for: route) {
                    check = checks.begin(route)
                    app.recordManagedModel(check, present: true)
                }
            } catch {
                result = (error.localizedDescription, nil)
            }
            guard checks.accepts(check, for: route) else { return }
            if let models = result.models {
                app.updateModels(models, for: routeSnapshot)
            }
            message = result.message
        }
    }

    private func remove(_ value: Route) {
        guard managed, value == route, names.contains(value.model), !app.pulling else { return }
        message = "Removing \(value.model)…"
        app.modelStatus = ""
        run(value) { [self] check in
            let client = try await value.client(app.inference.runtime)
            guard checks.accepts(check, for: route) else { throw CancellationError() }
            try await client.remove(model: value.model)
            guard checks.accepts(check, for: route) else { throw CancellationError() }
            app.recordManagedModel(check, present: false)
            let removed = "Model removed. Use Refresh to update the list."
            completedRemoval = removed
            guard let models = try? await client.models() else { return (removed, nil) }
            if models.contains(value.model) {
                return ("This model is still listed. Use Refresh to check again.", models)
            }
            return ("Removed \(value.model).", models)
        }
    }

    private func saveKey() {
        do {
            try app.changeModelKey {
                try ModelKeychain.save(secret, kind: route.connection.kind, baseURL: route.url)
            }
            secret = ""
            message = "Key saved for \(route.host)."
        } catch { message = error.localizedDescription }
    }
    private func removeKey() {
        do {
            try app.changeModelKey {
                try ModelKeychain.delete(kind: route.connection.kind, baseURL: route.url)
            }
            secret = ""
            message = "Key removed."
        } catch { message = error.localizedDescription }
    }
    private func connect(infer: Bool) {
        let value = route
        message = infer ? "Checking JSON output…" : "Looking for models…"
        run(value, refreshing: !infer) { [app, classifier] _ in
            if infer {
                let request =
                    classifier
                    ? Planner.classification(
                        goal: "Scroll down", action: .scroll(540, at: nil), app: "Example", rules: "")
                    : try Planner.request(
                        goal: "Answer with only the word Ready.", preferences: "",
                        scene: Flight.Observation(app: "Example", pid: 0, displayID: 0), history: [],
                        guide: true)
                let reply = try await value.predict(request, runtime: app.inference.runtime)
                if classifier {
                    let verdict = try Planner.verdict(reply.text)
                    return ("Ready · Classifier returned “\(verdict.rawValue)”.", nil)
                }
                guard case .answer = try Planner.decode(reply.text) else {
                    throw FlightError.message("Connected, but the model didn’t return a valid answer.")
                }
                return ("Ready · \(value.model) returned a valid answer.", nil)
            }
            let client = try await value.client(app.inference.runtime)
            let available = try await client.models()
            if available.isEmpty, value.connection.kind != .ollama {
                return ("No models listed. Enter a chat model ID. Test model is optional.", available)
            }
            let summary =
                available.isEmpty
                ? "Connected. No models installed."
                : (available.count == 1 ? "1 model available." : "\(available.count) models available.")
            return (summary, available)
        }
    }
}
