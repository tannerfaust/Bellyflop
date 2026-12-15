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
                  --diagnose           Print local setup status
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
            print("Ollama runtime \(Runtime.installed ? "installed" : "absent")")
            print("Screen recording \(CGPreflightScreenCaptureAccess() ? "allowed" : "off")")
            print("Accessibility \(AXIsProcessTrusted() ? "allowed" : "off")")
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
