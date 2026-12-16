import Foundation

/// All positions use 0...1000 from the top left of the current screen.
public struct Point: Codable, Sendable, Equatable {
    public var x, y: Int
    public init(_ x: Int, _ y: Int) {
        self.x = x
        self.y = y
    }
}

public struct Mark: Sendable, Equatable {
    public enum Kind: String, Codable, Sendable { case pointer, circle, box, line, note }
    public let kind: Kind
    public let start: Point
    public let end: Point?
    public let text: String
    public let color, background: String?
    public init(
        _ kind: Kind, at start: Point, to end: Point? = nil, text: String = "", color: String? = nil,
        background: String? = nil
    ) {
        self.kind = kind
        self.start = start
        self.end = end
        self.text = text
        self.color = color
        self.background = background
    }
}

public enum Pace: String, Codable, CaseIterable, Sendable { case deliberate, balanced, fast }

public enum Action: Equatable, Sendable {
    case open(String)
    case visit(BrowserVisit)
    case named(NamedStep)
    case move(Point)
    case click(Point, count: Int, right: Bool)
    case drag(Point, Point)
    case scroll(Int, at: Point?)
    case type(String)
    case key(String)
    case mark(Mark)
    case sketch([Mark], caption: String)
    case clear
    case wait(Int)
    case answer(String)
    case ask(String)
}

public struct Observation: Sendable {
    private let captureID = UUID()

    /// A copied observation retains its identity. A fresh read can return identical content.
    public func isSameCapture(as other: Observation) -> Bool { captureID == other.captureID }

    public let app: String
    public let pid: Int32
    public let displayID: UInt32
    public let jpeg: Data?
    public let text: String
    public let secure: Bool
    public init(
        app: String, pid: Int32, displayID: UInt32, jpeg: Data? = nil, text: String = "", secure: Bool = false
    ) {
        self.app = app
        self.pid = pid
        self.displayID = displayID
        self.jpeg = jpeg
        self.text = text
        self.secure = secure
    }
}

@MainActor public protocol Computer: AnyObject {
    func observe(image: Bool, ocr: Bool) async throws -> Observation
    func pinKeyboardTarget() throws -> VoiceTarget?
    func pinBrowserTarget(_ browser: BrowserVisit.Browser) throws -> VoiceTarget
    func checkTypingTarget(on scene: Observation) throws
    func checkFormField(_ label: String, characters: Int, on scene: Observation) throws
    func prepareNamedStep(_ step: NamedStep, on scene: Observation) throws
    /// Find starts on a document or page. No text field is required until after Command-F.
    func checkFindOrigin(on scene: Observation, afterWait: Bool) throws
    func observeFindField(after scene: Observation) async throws -> Observation
    func label(at point: Point, in scene: Observation) -> String
    func perform(_ action: Action, on scene: Observation, pace: Pace) async throws
    func clear()
    func endObservation()
    func restyleLastMark(color: String?, background: String?) throws
    func resizeLastMark(larger: Bool) throws
    func removeLastMark() throws
}

extension Computer {
    public func pinKeyboardTarget() throws -> VoiceTarget? { nil }
    public func pinBrowserTarget(_ browser: BrowserVisit.Browser) throws -> VoiceTarget {
        throw FlightError.message("Select the page in \(browser.rawValue) first.")
    }
    public func checkTypingTarget(on scene: Observation) throws {}
    public func checkFormField(_ label: String, characters: Int, on scene: Observation) throws {
        throw FlightError.message("This app does not expose labelled text fields.")
    }
    public func prepareNamedStep(_ step: NamedStep, on scene: Observation) throws {
        throw FlightError.message("This app does not expose named controls.")
    }
    public func checkFindOrigin(on scene: Observation, afterWait: Bool) throws {}
    public func observeFindField(after scene: Observation) async throws -> Observation {
        throw FlightError.message("This app does not expose a Find field.")
    }
    public func label(at point: Point, in scene: Observation) -> String {
        LabelMap(scene.text).nearest(point)
    }
    public func endObservation() {}
    public func restyleLastMark(color: String?, background: String?) throws {
        throw FlightError.message("This window does not support editing drawings.")
    }
    public func resizeLastMark(larger: Bool) throws {
        throw FlightError.message("This window does not support resizing drawings.")
    }
    public func removeLastMark() throws {
        throw FlightError.message("This window does not support removing a drawing.")
    }
}
