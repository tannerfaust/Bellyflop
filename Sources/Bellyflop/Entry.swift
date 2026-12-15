import AVFoundation
import AppKit
import Flight

@main
enum Entry {
    @MainActor static func main() {
        let args = CommandLine.arguments
        switch args.dropFirst().first {
        case "--help", "-h":
            print(
                """
                Bellyflop · Mac desktop assistant
                  --preview 'command'  Show how a request routes without running it
                  --smoke-test         Exercise the command panel without controlling other apps
                  --access             Open the Access page without starting capture
                  --diagnose           Print local setup status
                  --install-live       Install verified local audio and vision model (Apple silicon)
                  --repair-live        Recheck model and runtime and replace damaged files
                  --check-local        Test the managed model on a synthetic prompt
                  --render DIRECTORY   Render UI samples with synthetic data
                """)
            return
        case "--preview":
            let text = args.dropFirst(2).joined(separator: " ")
            if text.isEmpty {
                print(Command.help)
                return
            }
            print(String(describing: Command.parse(text)))
            return
        case "--diagnose":
            let preferences = Preferences.load()
            let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
            let voice = ModelSummary.voice(
                preferences, installed: SpeechWeights.installed,
                helper: SpeechWeights.executable != nil)
            let live = ModelSummary.live(preferences.liveEngine, installed: LiveAssets.current.installed)
            print("Bellyflop " + (version ?? "source build"))
            print("Planner " + preferences.planner.connection.rawValue)
            print("Voice " + voice.name + " · " + voice.detail)
            print("Live " + live.name + " · " + live.detail)
            print(
                "Classifier " + (preferences.useClassifier ? preferences.classifier.connection.rawValue : "off")
            )
            print("Ollama runtime \(Runtime.installed ? "installed" : "absent")")
            print("Screen recording \(CGPreflightScreenCaptureAccess() ? "allowed" : "off")")
            print("Accessibility \(AXIsProcessTrusted() ? "allowed" : "off")")
            print("Post events \(CGPreflightPostEventAccess() ? "allowed" : "off")")
            print(
                "Microphone \(AVCaptureDevice.authorizationStatus(for:.audio) == .authorized ? "allowed" : "off")"
            )
            print("Gemma 4 E2B \(LiveAssets.current.installed ? "installed" : "absent")")
            return
        case "--install-live", "--repair-live":
            Task {
                do {
                    try await LiveAssets.current.install(repair: args[1] == "--repair-live") {
                        message, progress in
                        print("\(Int(progress * 100))%  \(message)")
                    }
                    guard LiveAssets.current.installed else { exit(1) }
                    print("Local Live installed.")
                    exit(0)
                } catch {
                    print(error.localizedDescription)
                    exit(1)
                }
            }
            RunLoop.main.run()
            return
        case "--check-local":
            _ = NSApplication.shared
            NSApp.setActivationPolicy(.prohibited)
            Task { await Diagnostics.checkLocal() }
            RunLoop.main.run()
            return
        case "--render":
            guard args.count == 3 else { exit(2) }
            _ = NSApplication.shared
            NSApp.setActivationPolicy(.prohibited)
            Task { await Diagnostics.render(URL(fileURLWithPath: args[2], isDirectory: true)) }
            RunLoop.main.run()
            return
        default: break
        }
        let application = NSApplication.shared
        let host = Host()
        application.setActivationPolicy(.regular)
        application.delegate = host
        withExtendedLifetime(host) { application.run() }
    }
}
