// Run from the package root. All geometry is drawn in a 1024 pt artboard.
import AppKit

let output = URL(fileURLWithPath: ".build/Bellyflop.iconset")
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

func rgb(_ n: Int) -> CGColor {
    CGColor(
        srgbRed: CGFloat(n >> 16) / 255, green: CGFloat(n >> 8 & 255) / 255, blue: CGFloat(n & 255) / 255,
        alpha: 1)
}
func draw(_ c: CGContext, size: Int) {
    c.translateBy(x: 0, y: CGFloat(size))
    c.scaleBy(x: CGFloat(size) / 1024, y: -CGFloat(size) / 1024)
    let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
    let path = CGPath(roundedRect: tile, cornerWidth: 185, cornerHeight: 185, transform: nil)
    c.saveGState()
    c.setShadow(
        offset: CGSize(width: 0, height: -15), blur: 22, color: NSColor.black.withAlphaComponent(0.28).cgColor)
    c.addPath(path)
    c.setFillColor(rgb(0x122071))
    c.fillPath()
    c.restoreGState()
    c.addPath(path)
    c.clip()
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let gradient = CGGradient(
        colorsSpace: space, colors: [rgb(0x568aff), rgb(0x2747ec), rgb(0x192bb4)] as CFArray,
        locations: [0, 0.58, 1])!
    c.drawLinearGradient(
        gradient, start: CGPoint(x: 400, y: 100), end: CGPoint(x: 600, y: 924),
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    c.addPath(path)
    c.setLineWidth(7)
    c.setStrokeColor(NSColor.white.withAlphaComponent(0.25).cgColor)
    c.strokePath()
    c.setLineCap(.round)
    c.setLineJoin(.round)
    func stroke(_ points: [(Double, Double)], _ width: CGFloat, _ color: Int) {
        c.setStrokeColor(rgb(color))
        c.setLineWidth(width)
        c.addLines(between: points.map { CGPoint(x: $0.0, y: $0.1) })
        c.strokePath()
    }
    func wave(y: Double, color: Int, width: CGFloat) {
        c.move(to: CGPoint(x: 240, y: y))
        for i in 0...3 {
            let x = 240.0 + 136.0 * Double(i)
            c.addCurve(
                to: CGPoint(x: x + 136, y: y), control1: CGPoint(x: x + 52, y: y + 36),
                control2: CGPoint(x: x + 84, y: y - 36))
        }
        c.setLineWidth(width)
        c.setStrokeColor(rgb(color))
        c.strokePath()
    }
    wave(y: 710, color: 0x85eaff, width: 45)
    if size >= 64 { wave(y: 790, color: 0x4086fb, width: 16) }
    // A flat dive. The arm passes below a sun-shaped head.
    c.saveGState()
    c.setShadow(offset: CGSize(width: 0, height: -12), blur: 18, color: rgb(0x1d34be))
    c.beginTransparencyLayer(auxiliaryInfo: nil)
    let white = 0xfffef4
    stroke([(243, 319), (317, 441), (504, 505), (615, 544), (779, 559)], 83, white)
    stroke([(215, 488), (325, 514), (490, 503)], 68, white)
    stroke([(406, 477), (533, 516)], 110, white)
    c.setFillColor(rgb(0xffae3c))
    c.fillEllipse(in: CGRect(x: 598, y: 305, width: 175, height: 175))
    c.endTransparencyLayer()
    c.restoreGState()
    if size >= 32 {
        stroke([(476, 245), (497, 310)], 29, 0xaceaff)
        stroke([(371, 305), (424, 353)], 29, 0xaceaff)
    }
}

for base in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let s = base * scale
        let c = CGContext(
            data: nil, width: s, height: s, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        draw(c, size: s)
        let image = NSBitmapImageRep(cgImage: c.makeImage()!)
        let file = "icon_\(base)x\(base)" + (scale == 2 ? "@2x" : "") + ".png"
        try image.representation(using: .png, properties: [:])!.write(to: output.appendingPathComponent(file))
    }
}
