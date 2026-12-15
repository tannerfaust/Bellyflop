import AppKit
import Flight

/// Shortcuts are named by US physical keys. Literal text is sent separately
/// as Unicode and does not depend on the current keyboard layout or clipboard.
struct KeyPress: Equatable {
    let code: CGKeyCode
    let flags: CGEventFlags

    private static let codes: [String: CGKeyCode] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9,
        "b": 11, "q": 12, "w": 13, "e": 14, "r": 15, "y": 16, "t": 17, "1": 18, "2": 19,
        "3": 20, "4": 21, "6": 22, "5": 23, "9": 25, "7": 26, "8": 28, "0": 29, "o": 31,
        "u": 32, "i": 34, "p": 35, "return": 36, "enter": 36, "l": 37, "j": 38, "k": 40,
        "n": 45, "m": 46, "tab": 48, "space": 49, "delete": 51, "backspace": 51,
        "escape": 53, "home": 115, "pageup": 116, "end": 119, "pagedown": 121,
        "left": 123, "right": 124, "down": 125, "up": 126,
    ]

    init(_ shortcut: String) throws {
        try Action.key(shortcut).validate()
        let keys = shortcut.lowercased().components(separatedBy: "+")
        var flags = CGEventFlags()
        for key in keys.dropLast() {
            let flag: CGEventFlags =
                switch key {
                case "cmd": .maskCommand
                case "shift": .maskShift
                case "ctrl", "control": .maskControl
                case "alt", "option": .maskAlternate
                default: throw DesktopError.invalidKey
                }
            guard !flags.contains(flag) else { throw DesktopError.invalidKey }
            flags.insert(flag)
        }
        guard let name = keys.last, let keyCode = Self.codes[name] else { throw DesktopError.invalidKey }
        self.flags = flags
        self.code = keyCode
    }

    static func chunks(_ string: String) -> [[UInt16]] {
        // Leave headroom in the Quartz event payload and don't bisect a surrogate pair.
        var chunks: [[UInt16]] = []
        var units: [UInt16] = []
        for scalar in string.unicodeScalars {
            if units.count + scalar.utf16.count > 16 {
                chunks.append(units)
                units.removeAll(keepingCapacity: true)
            }
            units.append(contentsOf: scalar.utf16)
        }
        if !units.isEmpty { chunks.append(units) }
        return chunks
    }
}

struct Input {
    private let source: CGEventSource
    private static let marker = Int64.random(in: 1...Int64.max)

    init() throws {
        guard let source = CGEventSource(stateID: .privateState) else { throw DesktopError.badEvent }
        // Do not suppress the user's own events while posting ours.
        source.localEventsSuppressionInterval = 0
        self.source = source
    }

    static func isOurs(_ event: CGEvent?) -> Bool {
        event?.getIntegerValueField(.eventSourceUserData) == marker
    }

    private func tag(_ event: CGEvent?) throws -> CGEvent {
        guard let event else { throw DesktopError.badEvent }
        event.setIntegerValueField(.eventSourceUserData, value: Self.marker)
        event.flags = []
        return event
    }

    func mouse(_ kind: CGEventType, at point: CGPoint, right: Bool = false, count: Int = 1) throws -> CGEvent {
        let event = try tag(
            CGEvent(
                mouseEventSource: source, mouseType: kind, mouseCursorPosition: point,
                mouseButton: right ? .right : .left))
        event.setIntegerValueField(.mouseEventClickState, value: Int64(count))
        return event
    }

    func scroll(_ distance: Int, at point: CGPoint) throws -> CGEvent {
        guard (-2400...2400).contains(distance) else { throw DesktopError.badEvent }
        let event = try tag(
            CGEvent(
                scrollWheelEvent2Source: source, units: .pixel, wheelCount: 1,
                wheel1: -Int32(distance), wheel2: 0, wheel3: 0))
        event.location = point
        return event
    }

    func keys(_ press: KeyPress? = nil, text: [UInt16] = []) throws -> [CGEvent] {
        try [true, false].map { down in
            let event = try tag(
                CGEvent(keyboardEventSource: source, virtualKey: press?.code ?? 0, keyDown: down))
            if let press {
                event.flags = press.flags
            } else {
                event.keyboardSetUnicodeString(stringLength: text.count, unicodeString: text)
            }
            return event
        }
    }

    static func path(from a: CGPoint, to b: CGPoint, pace: Pace) -> [CGPoint] {
        let distance = hypot(b.x - a.x, b.y - a.y)
        let limit =
            switch pace {
            case .deliberate: 35
            case .balanced: 16
            case .fast: 4
            }
        let count = max(1, min(limit, Int((distance / 9).rounded(.up))))
        return (1...count).map { step in
            let t = CGFloat(step) / CGFloat(count)
            let s = t * t * (3 - 2 * t)
            return CGPoint(x: a.x + s * (b.x - a.x), y: a.y + s * (b.y - a.y))
        }
    }
}
