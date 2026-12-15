import AppKit

@main
@MainActor
private enum FieldMain {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        Task {
            do {
                let app = Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent(
                    "FieldPad.app")
                try await FieldRoutine.run(padURL: app)
                exit(0)
            } catch {
                print("Field check stopped. \(error.localizedDescription)")
                exit(1)
            }
        }
        app.run()
    }
}
