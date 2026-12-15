import AppKit
import Flight

/// The model uses normalized top-left coordinates. Quartz and the overlay's flipped
/// view are also top-left. Only window placement uses the AppKit bottom-left space.
struct DisplaySpace: Equatable, Sendable {
    let id: CGDirectDisplayID
    let quartz: CGRect
    let appKit: CGRect

    @MainActor static func underPointer() throws -> DisplaySpace {
        let location = NSEvent.mouseLocation
        guard
            let screen = NSScreen.screens.first(where: { NSMouseInRect(location, $0.frame, false) })
                ?? NSScreen.main
        else {
            throw DesktopError.display
        }
        return try make(screen)
    }

    @MainActor static func resolve(_ id: CGDirectDisplayID) throws -> DisplaySpace {
        guard let screen = NSScreen.screens.first(where: { number($0) == id }) else {
            throw DesktopError.display
        }
        return try make(screen)
    }

    @MainActor private static func number(_ screen: NSScreen) -> CGDirectDisplayID? {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }

    @MainActor private static func make(_ screen: NSScreen) throws -> DisplaySpace {
        guard let id = number(screen), CGDisplayIsActive(id) != 0 else { throw DesktopError.display }
        return DisplaySpace(id: id, quartz: CGDisplayBounds(id), appKit: screen.frame)
    }

    func local(_ point: Point) throws -> CGPoint {
        guard (0...1000).contains(point.x), (0...1000).contains(point.y) else {
            throw DesktopError.coordinate
        }
        // 1000 is the final pixel on this display, never the first on its neighbor.
        return CGPoint(
            x: min(quartz.width - 1, CGFloat(point.x) * quartz.width / 1000),
            y: min(quartz.height - 1, CGFloat(point.y) * quartz.height / 1000)
        )
    }

    func position(_ point: Point) throws -> CGPoint {
        let local = try local(point)
        return CGPoint(x: quartz.minX + local.x, y: quartz.minY + local.y)
    }

    func windowPoint(_ global: CGPoint) -> CGPoint {
        CGPoint(x: appKit.minX + global.x - quartz.minX, y: appKit.maxY - (global.y - quartz.minY))
    }

    /// AX positions and sizes are global Quartz points. A window may straddle
    /// two displays even though the actual text field is entirely on one.
    func verifyKeyboardFocus(element: CGRect?, window: CGRect?) throws {
        let targets = [element, window].compactMap { $0 }.filter {
            !$0.isEmpty && !$0.isInfinite && $0.minX.isFinite && $0.minY.isFinite && $0.width.isFinite
                && $0.height.isFinite
        }
        // A single pixel on the old display is not enough to identify an editor.
        // When the window spans monitors, let the visible part of the field decide.
        guard let first = targets.first else { throw DesktopError.keyboardDisplay }
        let visible = targets.dropFirst().reduce(first) { $0.intersection($1) }
        let overlap = visible.intersection(quartz)
        guard !overlap.isEmpty, overlap.width >= min(quartz.width, visible.width) / 2,
            overlap.height >= min(quartz.height, visible.height) / 2
        else {
            throw DesktopError.keyboardDisplay
        }
    }

    var captureSize: CGSize {
        // Keep sufficient detail for OCR without shipping Retina-sized frames.
        let scale = min(1.5, 1920 / max(quartz.width, quartz.height))
        return CGSize(width: (quartz.width * scale).rounded(), height: (quartz.height * scale).rounded())
    }
}

enum DesktopError: LocalizedError {
    case display, coordinate, recording, noFrame, unavailable, inaccessible, stale, secure, protectedApp
    case unknownApp, invalidKey, badEvent, obstruction, inactive, changed, keyboardDisplay
    case recognitionBusy, missingMark, invalidColor, missingLabel, markLimit
    case noEditor, noFindField

    var errorDescription: String? {
        switch self {
        case .display: "The display changed. Move your pointer to the right screen and try again."
        case .keyboardDisplay:
            "Couldn’t locate the keyboard target on this display. Move your pointer to the active app and retry."
        case .coordinate: "The requested position is outside the display."
        case .recording: "Allow Screen Recording for Bellyflop, then quit and reopen it."
        case .recognitionBusy: "Text recognition is still starting. Wait a moment and try again."
        case .noFrame: "The screen stream stopped. Check Screen Recording access and try again."
        case .unavailable: "Bellyflop could not isolate its own windows from the screen stream."
        case .inaccessible: "Allow Accessibility for Bellyflop to control other apps."
        case .stale: "The app or field changed. Check the destination and review the request again."
        case .noEditor: "Click an editable text field in the other app, then come back and resend your request."
        case .noFindField: "No Find field appeared in this window. No search text was entered."
        case .secure: "A protected field has focus. Finish that step yourself."
        case .protectedApp: "Bellyflop cannot read or control this app. Complete the step manually."
        case .changed: "The target changed. Check the screen and try again."
        case .unknownApp: "No matching app found. Use the exact name shown in Applications."
        case .invalidKey: "That keyboard shortcut is unavailable."
        case .badEvent: "Could not create that input event."
        case .obstruction: "A Bellyflop window covers the target. Move it aside and retry."
        case .inactive: "Start a task before capturing or controlling the screen."
        case .missingMark: "Add a note or drawing first."
        case .missingLabel: "The last drawing has no text to resize."
        case .markLimit: "That drawing has reached its size limit."
        case .invalidColor: "Use a color name like blue or a six-digit hex color."
        }
    }
}
