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
        let bounds = drawing.bounds
        let frame = CGRect(
            x: display.appKit.minX + bounds.minX, y: display.appKit.maxY - bounds.maxY,
            width: bounds.width, height: bounds.height)
        let panel = OverlayPanel(frame)
        let view = Canvas(frame: CGRect(origin: .zero, size: bounds.size))
        view.drawing = drawing
        panel.contentView = view
        panel.orderFrontRegardless()
        marks.append(panel)
        if marks.count > 24 { marks.removeFirst().orderOut(nil) }
        trackHover()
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
        guard let hovered else { return }
        hovered.orderOut(nil)
        marks.removeAll { $0 === hovered }
        self.hovered = nil
        closePanel?.orderOut(nil)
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
        return rgb.redComponent * 0.299 + rgb.greenComponent * 0.587 + rgb.blueComponent * 0.114 > 0.58
            ? ink : .white
    }
}

@MainActor
struct Artwork {
    let kind: Mark.Kind
    let bounds: CGRect
    let shape: NSBezierPath?
    let color: NSColor
    let fill: NSColor
    let label: NSAttributedString
    let bubble: CGRect

    init(_ mark: Mark, on display: DisplaySpace) throws {
        kind = mark.kind
        color = Palette.parse(mark.color) ?? Palette.blue
        fill = Palette.parse(mark.background) ?? Palette.ink
        let start = try display.local(mark.start)
        let end = try mark.end.map(display.local)
        let target: CGRect
        if let end, start != end {
            target = CGRect(
                x: min(start.x, end.x), y: min(start.y, end.y),
                width: max(2, abs(start.x - end.x)), height: max(2, abs(start.y - end.y)))
        } else {
            target = CGRect(x: start.x - 48, y: start.y - 22, width: 96, height: 44)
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
            line.line(to: end ?? CGPoint(x: start.x + 72, y: start.y))
            shape = line
        case .note: shape = nil
        }

        let foreground = kind == .note ? Palette.parse(mark.color) : nil
        let body = mark.text.isEmpty && kind == .note ? "Here" : mark.text
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 2
        style.lineBreakMode = .byWordWrapping
        label = NSAttributedString(
            string: body,
            attributes: [
                .font: NSFont.systemFont(ofSize: 14, weight: .medium),
                .paragraphStyle: style, .foregroundColor: foreground ?? Palette.contrasting(fill),
            ])
        let frame = shape?.bounds ?? CGRect(origin: start, size: .zero)
        if body.isEmpty {
            bubble = .null
        } else {
            let screen = display.quartz.size
            let text = label.boundingRect(
                with: CGSize(width: min(310, screen.width - 50), height: screen.height - 50),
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

    static func draw(_ path: NSBezierPath, color: NSColor, filled: Bool) {
        path.lineCapStyle = .round
        path.lineWidth = filled ? 4 : 6
        NSColor.white.setStroke()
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
        if let path = art.shape { Artwork.draw(path, color: art.color, filled: art.kind == .pointer) }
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
