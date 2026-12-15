import Desktop
import Flight
import SwiftUI

/// A simulated design tool with its own state, actions and coordinate system.
/// The simulator never calls desktop APIs, even for an unsupported action.
@MainActor final class Practice: Computer, ObservableObject {
    struct Swatch: Identifiable, Equatable {
        let name: String
        let color: Color
        let x: Int
        var id: String { name }
    }
    static let choices = [
        Swatch(name: "Mint", color: Color(red: 0.38, green: 0.86, blue: 0.72), x: 195),
        Swatch(name: "Coral", color: Color(red: 1, green: 0.48, blue: 0.4), x: 500),
        Swatch(name: "Sky", color: .sky, x: 805),
    ]
    static let task = "Select Coral, then click Apply. Once the screen says Applied Coral, answer Done."
    @Published var selection: Swatch?
    @Published var applied: Swatch?
    @Published var pointer: Point?
    @Published var status = "Ready"
    @Published var phase = Phase.idle
    @Published var count = 0
    private var runner: Runner?

    func begin(model: Inference, config: Preferences, vision: Bool) {
        // Isolate the practice history from conversation and custom instructions.
        let inference = Inference(runtime: model.runtime)
        inference.config = config
        begin(reasoner: inference, config: config, vision: vision)
    }

    func begin(reasoner: any Reasoner, config: Preferences, vision: Bool) {
        reset()
        let r = Runner(computer: self, model: reasoner)
        runner = r
        r.onPhase = { [weak self] phase in
            guard let self else { return }
            self.phase = phase
            self.count = self.runner?.calls ?? 0
            switch phase {
            case .running(let s): status = s
            case .approval(let check):
                status = check.kind == .sharing ? Self.sharing(config, vision: vision) : check.detail
                pointer = check.point
            case .failed(let reason): status = reason
            case .done(let reply):
                status =
                    applied?.name == "Coral"
                    ? "Passed · Coral applied"
                    : "The model finished without applying Coral. \(reply.prefix(120))"
            default: break
            }
        }
        var settings = config.settings
        let recipients = Set(config.destinations)
        settings.destination = recipients.isEmpty ? nil : recipients.sorted().joined(separator: " + ")
        settings.classifierSharing = .withPlanner
        settings.mode = .review
        settings.sight = vision ? .vision : .text
        settings.preferences = ""
        settings.rules = ""
        settings.maxSteps = 6
        settings.maxCalls = min(16, settings.maxCalls)
        r.submit(Self.task, settings: settings)
    }

    private static func sharing(_ config: Preferences, vision: Bool) -> String {
        var recipients: [String] = []
        if config.planner.remote {
            let sample = vision ? "sample text and palette image" : "sample text"
            recipients.append(
                "Planner at \(config.planner.host) receives the practice task, actions and \(sample).")
        }
        if config.useClassifier, config.classifier.remote {
            recipients.append(
                "Classifier at \(config.classifier.host) receives the practice task and proposed actions.")
        }
        recipients.append("Allow sharing for this run? Provider charges may apply.")
        return recipients.joined(separator: "\n")
    }

    func accept(_ check: Approval) { runner?.approve(check) }
    func reset() {
        runner?.stop()
        runner = nil
        pointer = nil
        applied = nil
        selection = nil
        count = 0
        phase = .idle
        status = "Ready"
    }
    var title: String {
        if let applied { return "Applied " + applied.name }
        if let selection { return "Selected " + selection.name }
        return "Choose a color"
    }
    func observe(image: Bool, ocr: Bool) async throws -> Flight.Observation {
        pointer = nil
        var labels = "[500,132] \(title)\n[195,435] Mint\n[500,435] Coral\n[805,435] Sky\n[500,805] Apply"
        var jpeg: Data?
        if image {
            let view = PaletteView(simulator: self).frame(width: 520, height: 184)
            let renderer = ImageRenderer(content: view)
            renderer.scale = 2
            guard let picture = renderer.cgImage else {
                throw FlightError.message("Practice image unavailable.")
            }
            // The vision drill uses the real OCR pipeline. The only pixels
            // come from the in-memory drawing, never the user's display.
            if ocr { labels = try await Frame.recognize(picture) }
            try Task.checkCancellation()
            jpeg = NSBitmapImageRep(cgImage: picture).representation(
                using: .jpeg, properties: [.compressionFactor: 0.9])
        }
        return Flight.Observation(app: "Palette", pid: 0, displayID: 0, jpeg: jpeg, text: ocr ? labels : "")
    }
    // Practice knows the whole tappable area. OCR centers are only estimates.
    private enum Target {
        case swatch(Swatch)
        case apply
    }
    private func hit(_ point: Point) -> Target? {
        if abs(point.y - 435) <= 125, let choice = Self.choices.first(where: { abs(point.x - $0.x) <= 126 }) {
            return .swatch(choice)
        }
        if abs(point.y - 805) <= 95 && abs(point.x - 500) <= 145 { return .apply }
        return nil
    }
    func label(at point: Point, in scene: Flight.Observation) -> String {
        switch hit(point) {
        case .swatch(let choice): choice.name
        case .apply: "Apply"
        case nil: ""
        }
    }
    func perform(_ action: Action, on scene: Flight.Observation, pace: Pace) async throws {
        try Task.checkCancellation()
        switch action {
        case .click(let point, 1, false):
            switch hit(point) {
            case .swatch(let chosen):
                selection = chosen
                applied = nil
            case .apply where selection != nil:
                applied = selection
            default:
                throw FlightError.message("The proposed click missed an enabled control.")
            }
        case .move(let point): pointer = point
        case .mark(let mark): pointer = mark.start
        case .clear: clear()
        default: throw FlightError.message("The practice window accepts clicks and pointers only.")
        }
    }
    func clear() { pointer = nil }
}

struct PaletteView: View {
    @ObservedObject var simulator: Practice
    var body: some View {
        Canvas { ctx, size in
            func point(_ x: Int, _ y: Int) -> CGPoint {
                CGPoint(x: Double(x) / 1000 * size.width, y: Double(y) / 1000 * size.height)
            }
            let shape = Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 15)
            ctx.fill(shape, with: .color(Color(white: 0.935)))
            if let applied = simulator.applied {
                ctx.fill(shape, with: .color(applied.color.opacity(0.45)))
            }
            ctx.draw(
                Text(simulator.title).font(.system(size: 15, weight: .semibold)).foregroundColor(.ink),
                at: point(500, 132))
            for item in Practice.choices {
                let rect = CGRect(
                    x: point(item.x - 126, 310).x, y: point(0, 310).y, width: size.width * 0.252,
                    height: size.height * 0.25)
                let path = Path(roundedRect: rect, cornerRadius: 9)
                ctx.fill(path, with: .color(item.color))
                if simulator.selection == item { ctx.stroke(path, with: .color(.ink), lineWidth: 2) }
                ctx.draw(
                    Text(item.name).font(.system(size: 14, weight: .medium)).foregroundColor(.ink),
                    at: point(item.x, 435))
            }
            let button = CGRect(
                x: point(355, 710).x, y: point(0, 710).y, width: size.width * 0.29, height: size.height * 0.19)
            ctx.fill(Path(roundedRect: button, cornerRadius: 18), with: .color(.ink))
            ctx.draw(
                Text("Apply").font(.system(size: 14, weight: .bold)).foregroundColor(.white),
                at: point(500, 805))
            if let p = simulator.pointer {
                let c = point(p.x, p.y)
                let ring = Path(ellipseIn: CGRect(x: c.x - 18, y: c.y - 18, width: 36, height: 36))
                ctx.stroke(ring, with: .color(.white), lineWidth: 5)
                ctx.stroke(ring, with: .color(.ink), lineWidth: 2.5)
            }
        }.accessibilityLabel("Practice palette. \(simulator.title)")
    }
}

struct PracticeView: View {
    let app: AppModel
    @StateObject private var drill = Practice()
    @State private var vision = false
    var body: some View {
        Heading(
            "Practice",
            "Try the planner and optional classifier on a simulated window. Your desktop and microphone stay off."
        )
        Text(Practice.task).fontWeight(.medium).fixedSize(horizontal: false, vertical: true)
        PaletteView(simulator: drill).frame(height: 184)
        HStack {
            if case .approval(let check) = drill.phase {
                Button(check.button) { drill.accept(check) }.id(check.id).buttonStyle(Primary(compact: true))
            }
            if drill.phase.active {
                Button("Stop") { drill.reset() }
            } else {
                Button("Run practice") {
                    drill.begin(model: app.inference, config: app.preferences, vision: vision)
                }.buttonStyle(Primary(compact: true))
                Toggle("Include sample image", isOn: $vision).help(
                    "Run on-device OCR on the palette and include the picture.")
            }
            Spacer()
            Text(drill.count == 1 ? "1 request" : "\(drill.count) requests").foregroundStyle(.secondary)
        }
        Text(drill.status).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        Divider()
        caption(
            "Uses \(app.preferences.planner.title). Review each proposed click. The ring marks the proposed position. Only the sample palette can change."
        )
        .onDisappear { drill.reset() }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("BellyflopStopPractice"))) { _ in
            drill.reset()
        }
    }
}
