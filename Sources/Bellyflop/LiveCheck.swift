import AppKit
import Flight
import Voice

extension AppModel {
    func testMicrophone() {
        if let micCheck {
            micCheck.cancel()
            return
        }
        guard live == nil, !listening, !starting, liveInstalled, !previewing else { return }
        checkStatus = "Preparing Gemma…"
        micCheck = Task {
            let model = LocalLive()
            defer {
                model.stop()
                micCheck = nil
            }
            do {
                try await model.start()
                try Task.checkCancellation()
                checkStatus = "Playing a test question…"
                let audio = try await AcousticCheck.run()
                try Task.checkCancellation()
                checkStatus = "Checking the answer…"
                let sample = LiveWindow(turn: 1, stage: .final, pcm: audio, jpeg: try Self.checkCard())
                let result = try await model.infer(sample, guide: true, instructions: "", history: [])
                try Task.checkCancellation()
                let heard = result.heard.lowercased()
                if heard.contains("colo"), heard.contains("button"), case .answer(let text) = result.action,
                    text.lowercased().contains("blue")
                {
                    checkStatus = "Passed. Gemma heard the question and saw the blue button."
                } else {
                    checkStatus = "Unexpected answer. Use the built-in speakers in a quiet room."
                }
            } catch { checkStatus = Task.isCancelled ? "Test cancelled." : error.localizedDescription }
        }
    }

    static func checkCard() throws -> Data {
        let image = NSImage(size: .init(width: 640, height: 360))
        image.lockFocus()
        NSColor.white.setFill()
        NSRect(x: 0, y: 0, width: 640, height: 360).fill()
        NSColor.systemBlue.setFill()
        NSBezierPath(roundedRect: .init(x: 116, y: 73, width: 408, height: 214), xRadius: 24, yRadius: 24)
            .fill()
        ("61" as NSString).draw(
            at: .init(x: 242, y: 104),
            withAttributes: [
                .font: NSFont.systemFont(ofSize: 126, weight: .bold), .foregroundColor: NSColor.white,
            ])
        image.unlockFocus()
        guard let tiff = image.tiffRepresentation, let bmp = NSBitmapImageRep(data: tiff),
            let data = bmp.representation(using: .jpeg, properties: [.compressionFactor: 0.92])
        else {
            throw FlightError.message("Couldn’t prepare the sample screen.")
        }
        return data
    }
}
