import AppKit
import Flight

/// Retained marks have independent, tightly fitted click-through windows.
/// Only their small hover control can ever intercept the user's clicks.
@MainActor
final class Overlay {
    private var marks: [OverlayPanel] = []
    private var cursor: OverlayPanel?
    private var closePanel: OverlayPanel?
    private weak var hovered: OverlayPanel?
    private var hoverTracking: Task<Void, Never>?

    func add(_ mark: Mark, on display: DisplaySpace) throws {
        let drawing = try Artwork(mark, on: display)
        let panel = OverlayPanel(drawing.windowFrame)
        let view = Canvas(frame: CGRect(origin: .zero, size: drawing.bounds.size))
        view.drawing = drawing
        panel.contentView = view
        panel.orderFrontRegardless()
        marks.append(panel)
        if marks.count > 24 { remove(marks[0]) }
        trackHover()
    }

    func restyleLast(color: String?, background: String?) throws {
        try editLast { try $0.restyled(color: color, background: background) }
    }

    func resizeLast(larger: Bool) throws {
        try editLast { current in
            let next = try current.resized(larger: larger)
            guard next.shape?.bounds != current.shape?.bounds || !next.label.isEqual(to: current.label)
            else { throw DesktopError.markLimit }
            return next
        }
    }

    private func editLast(_ update: (Artwork) throws -> Artwork) throws {
        guard let panel = marks.last, let canvas = panel.contentView as? Canvas, let current = canvas.drawing
        else {
            throw DesktopError.missingMark
        }
        let next = try update(current)
        canvas.drawing = next
        if next.windowFrame != current.windowFrame {
            panel.setFrame(next.windowFrame, display: false)
            if hovered === panel {
                hovered = nil
                closePanel?.orderOut(nil)
            }
        }
        canvas.needsDisplay = true
    }

    func removeLast() throws {
        guard let panel = marks.last else { throw DesktopError.missingMark }
        remove(panel)
    }

    func showCursor(at point: CGPoint, on display: DisplaySpace, preview: Bool = false) {
        let p = display.windowPoint(point)
        let origin = CGPoint(x: p.x - 40, y: p.y - 40)
        if cursor == nil {
            let frame = CGRect(origin: origin, size: CGSize(width: 80, height: 80))
            let panel = OverlayPanel(frame)
            panel.contentView = CursorView(frame: CGRect(origin: .zero, size: frame.size))
            panel.setAccessibilityElement(false)
            panel.contentView?.setAccessibilityElement(false)
            cursor = panel
        }
        (cursor?.contentView as? CursorView)?.preview = preview
        cursor?.setFrameOrigin(origin)
        if cursor?.isVisible == false { cursor?.orderFrontRegardless() }
    }

    func hideCursor() { cursor?.orderOut(nil) }

    func clear() {
        for panel in marks { panel.orderOut(nil) }
        marks.removeAll()
        stopHover()
        hideCursor()
    }

    private func stopHover() {
        hoverTracking?.cancel()
        hoverTracking = nil
        hovered = nil
        closePanel?.orderOut(nil)
    }

    private func trackHover() {
        guard hoverTracking == nil else { return }
        hoverTracking = Task { [weak self] in
            while !Task.isCancelled && self != nil {
                self?.updateHover()
                try? await Task.sleep(for: .milliseconds(80))
            }
        }
    }

    private func updateHover() {
        let location = NSEvent.mouseLocation
        if let closePanel, closePanel.isVisible, closePanel.frame.contains(location) { return }
        let panel = marks.last { $0.frame.contains(location) }
        guard hovered !== panel else { return }
        hovered = panel
        guard let panel else {
            closePanel?.orderOut(nil)
            return
        }
        if closePanel == nil {
            let frame = NSRect(x: 0, y: 0, width: 22, height: 22)
            let close = OverlayPanel(frame)
            let button = CloseButton(frame: frame)
            button.target = self
            button.action = #selector(removeHovered)
            button.title = ""
            button.isBordered = false
            button.image = NSImage(
                systemSymbolName: "xmark.circle.fill", accessibilityDescription: "Remove annotation")
            button.imageScaling = .scaleProportionallyUpOrDown
            button.contentTintColor = Palette.ink
            button.wantsLayer = true
            button.layer?.backgroundColor = NSColor.white.cgColor
            button.layer?.cornerRadius = 11
            close.contentView = button
            close.ignoresMouseEvents = false
            closePanel = close
        }
        let visible = panel.screen?.visibleFrame ?? panel.frame
        let x = min(visible.maxX - 22, max(visible.minX, panel.frame.minX))
        let y = min(visible.maxY - 22, max(visible.minY, panel.frame.maxY - 22))
        closePanel?.setFrameOrigin(CGPoint(x: x, y: y))
        closePanel?.orderFrontRegardless()
    }

    @objc private func removeHovered() {
        if let hovered { remove(hovered) }
    }

    private func remove(_ panel: OverlayPanel) {
        if hovered === panel {
            hovered = nil
            closePanel?.orderOut(nil)
        }
        panel.orderOut(nil)
        marks.removeAll { $0 === panel }
        if marks.isEmpty { stopHover() }
    }
}

private final class CloseButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private final class OverlayPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    // Preserve alignment even at the menu bar and at non-primary display edges.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    init(_ frame: NSRect) {
        super.init(
            contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        hasShadow = false
        backgroundColor = .clear
        ignoresMouseEvents = true
        hidesOnDeactivate = false
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        animationBehavior = .none
        isReleasedWhenClosed = false
    }
}

enum Palette {
    static let ink = NSColor(srgbRed: 0.063, green: 0.097, blue: 0.17, alpha: 1)
    static let blue = NSColor(srgbRed: 0.12, green: 0.31, blue: 0.97, alpha: 1)
    static let orange = NSColor(srgbRed: 1, green: 0.38, blue: 0.13, alpha: 1)

    static func parse(_ spec: String?) -> NSColor? {
        guard let name = spec?.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        let named: [String: NSColor] = [
            "black": .black, "white": .white, "blue": blue, "orange": orange, "red": .systemRed,
            "yellow": .systemYellow, "green": .systemGreen, "pink": .systemPink, "purple": .systemPurple,
            "teal": .systemTeal, "gray": .gray, "grey": .gray, "cyan": .systemCyan, "indigo": .systemIndigo,
        ]
        if let color = named[name] { return color }
        let digits = name.hasPrefix("#") ? String(name.dropFirst()) : name
        guard digits.count == 6, digits.allSatisfy(\.isHexDigit), let rgb = UInt32(digits, radix: 16) else {
            return nil
        }
        return NSColor(
            srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat(rgb >> 8 & 255) / 255,
            blue: CGFloat(rgb & 255) / 255, alpha: 1)
    }

    static func contrasting(_ fill: NSColor) -> NSColor {
        guard let rgb = fill.usingColorSpace(.sRGB) else { return .white }
        func linear(_ value: CGFloat) -> CGFloat {
            value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        let light =
            linear(rgb.redComponent) * 0.2126 + linear(rgb.greenComponent) * 0.7152
            + linear(rgb.blueComponent) * 0.0722
        return light > 0.2 ? ink : .white
    }
}

@MainActor
struct Artwork {
    private let mark: Mark
    private let display: DisplaySpace
    private let pointSize: CGFloat
    private let shapeScale: CGFloat
    let kind: Mark.Kind
    let bounds: CGRect
    let shape: NSBezierPath?
    let color: NSColor
    let fill: NSColor
    let outline: NSColor
    let label: NSAttributedString
    let bubble: CGRect

    var windowFrame: CGRect {
        CGRect(
            x: display.appKit.minX + bounds.minX, y: display.appKit.maxY - bounds.maxY,
            width: bounds.width, height: bounds.height)
    }

    init(_ mark: Mark, on display: DisplaySpace) throws {
        try self.init(mark, on: display, pointSize: 14, shapeScale: 1)
    }

    private init(_ mark: Mark, on display: DisplaySpace, pointSize: CGFloat, shapeScale: CGFloat) throws {
        self.mark = mark
        self.display = display
        self.pointSize = min(34, max(10, pointSize))
        self.shapeScale = shapeScale
        kind = mark.kind
        let foreground = Palette.parse(mark.color)
        let background = Palette.parse(mark.background)
        color = foreground ?? Palette.blue
        fill = background ?? foreground.map(Palette.contrasting) ?? Palette.ink
        outline = background ?? Palette.contrasting(color)
        let start = try display.local(mark.start)
        let end = try mark.end.map(display.local)
        let screen = display.quartz.size
        let target: CGRect
        if let end, start != end {
            let width = max(2, abs(start.x - end.x))
            let height = max(2, abs(start.y - end.y))
            target = CGRect(
                x: min(start.x, end.x, screen.width - width), y: min(start.y, end.y, screen.height - height),
                width: width, height: height)
        } else {
            target = CGRect(
                x: max(0, min(screen.width - 96, start.x - 48)),
                y: max(0, min(screen.height - 44, start.y - 22)), width: 96, height: 44)
        }
        switch kind {
        case .pointer:
            shape = Self.arrow(
                start, dx: start.x > display.quartz.width - 45 ? -1 : 1,
                dy: start.y > display.quartz.height - 45 ? -1 : 1)
        case .circle: shape = NSBezierPath(ovalIn: target)
        case .box: shape = NSBezierPath(roundedRect: target, xRadius: 9, yRadius: 9)
        case .line:
            let line = NSBezierPath()
            line.move(to: start)
            line.line(to: end ?? CGPoint(x: start.x + (start.x < screen.width - 72 ? 72 : -72), y: start.y))
            shape = line
        case .note: shape = nil
        }

        // Always transform the validated original geometry, avoiding cumulative
        // rounding and keeping the center and line direction fixed.
        if let shape, shapeScale != 1 {
            let rect = shape.bounds
            shape.transform(
                using: AffineTransform(
                    m11: shapeScale, m12: 0, m21: 0, m22: shapeScale,
                    tX: rect.midX * (1 - shapeScale), tY: rect.midY * (1 - shapeScale)))
        }
        let body = mark.text.isEmpty && kind == .note ? "Here" : mark.text
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 2
        style.lineBreakMode = .byWordWrapping
        label = NSAttributedString(
            string: body,
            attributes: [
                .font: NSFont.systemFont(ofSize: self.pointSize, weight: .medium),
                .paragraphStyle: style, .foregroundColor: foreground ?? Palette.contrasting(fill),
            ])
        let frame = shape?.bounds ?? CGRect(origin: start, size: .zero)
        if body.isEmpty {
            bubble = .null
        } else {
            let text = label.boundingRect(
                with: CGSize(
                    width: min(max(310, self.pointSize * 22), screen.width - 50), height: screen.height - 50),
                options: [.usesLineFragmentOrigin, .usesFontLeading])
            let width = ceil(text.width) + 26
            let height = ceil(text.height) + 18
            let x = frame.midX - width / 2
            let y =
                kind == .note
                ? start.y - height / 2
                : (frame.maxY + height + 18 < screen.height ? frame.maxY + 10 : frame.minY - height - 10)
            bubble = CGRect(
                x: max(8, min(screen.width - width - 8, x)),
                y: max(8, min(screen.height - height - 8, y)), width: width, height: height)
        }
        bounds = (shape?.bounds ?? .null).union(bubble).insetBy(dx: -12, dy: -12).integral
    }

    func restyled(color: String?, background: String?) throws -> Artwork {
        let changes = [color, background].compactMap { $0 }
        guard !changes.isEmpty && changes.allSatisfy({ Palette.parse($0) != nil }) else {
            throw DesktopError.invalidColor
        }
        let updated = Mark(
            kind, at: mark.start, to: mark.end, text: mark.text,
            color: color ?? mark.color, background: background ?? mark.background)
        return try Artwork(updated, on: display, pointSize: pointSize, shapeScale: shapeScale)
    }

    func resized(larger: Bool) throws -> Artwork {
        if label.length > 0 {
            return try Artwork(
                mark, on: display, pointSize: pointSize + (larger ? 2 : -2), shapeScale: shapeScale)
        }
        guard kind != .pointer, let rect = shape?.bounds else { throw DesktopError.missingLabel }
        let screen = display.quartz.size
        func available(_ center: CGFloat, _ span: CGFloat, _ edge: CGFloat) -> CGFloat {
            guard span > 0 else { return .infinity }
            return 2 * (min(center, edge - center) - 3) / span
        }
        let fit = min(
            available(rect.midX, rect.width, screen.width),
            available(rect.midY, rect.height, screen.height))
        let next = larger ? min(4, shapeScale * max(1, min(1.25, fit))) : max(0.25, shapeScale / 1.25)
        return try Artwork(mark, on: display, pointSize: pointSize, shapeScale: next)
    }

    static func arrow(_ point: CGPoint, dx: CGFloat = 1, dy: CGFloat = 1) -> NSBezierPath {
        let path = NSBezierPath()
        path.move(to: point)
        for (x, y): (CGFloat, CGFloat) in [(26, 13), (15, 16), (10, 27)] {
            path.line(to: CGPoint(x: point.x + x * dx, y: point.y + y * dy))
        }
        path.close()
        path.lineJoinStyle = .round
        return path
    }

    static func draw(_ path: NSBezierPath, color: NSColor, filled: Bool, outline: NSColor = .white) {
        path.lineCapStyle = .round
        path.lineWidth = filled ? 4 : 6
        outline.setStroke()
        path.stroke()
        color.set()
        if filled {
            path.fill()
        } else {
            path.lineWidth = 3
            path.stroke()
        }
    }
}

private final class Canvas: NSView {
    override var isFlipped: Bool { true }
    var drawing: Artwork?

    override func draw(_ dirtyRect: NSRect) {
        guard let art = drawing, let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        defer { context.restoreGState() }
        context.translateBy(x: -art.bounds.minX, y: -art.bounds.minY)
        context.setShadow(
            offset: CGSize(width: 0, height: -2), blur: 6,
            color: NSColor.black.withAlphaComponent(0.24).cgColor)
        if let path = art.shape {
            Artwork.draw(path, color: art.color, filled: art.kind == .pointer, outline: art.outline)
        }
        if !art.bubble.isNull {
            art.fill.setFill()
            NSBezierPath(roundedRect: art.bubble, xRadius: 12, yRadius: 12).fill()
            context.setShadow(offset: .zero, blur: 0, color: nil)
            art.label.draw(
                with: art.bubble.insetBy(dx: 13, dy: 9), options: [.usesLineFragmentOrigin, .usesFontLeading])
        }
    }
}

private final class CursorView: NSView {
    override var isFlipped: Bool { true }
    var preview = false { didSet { if oldValue != preview { needsDisplay = true } } }

    override func draw(_ dirtyRect: NSRect) {
        let center = CGPoint(x: 40, y: 40)
        let ring = NSBezierPath(ovalIn: CGRect(x: 23, y: 23, width: 34, height: 34))
        if preview {
            Artwork.draw(ring, color: Palette.orange, filled: false)
        } else {
            Palette.blue.withAlphaComponent(0.17).setFill()
            ring.fill()
        }
        Artwork.draw(Artwork.arrow(center), color: Palette.blue, filled: true)
    }
}
