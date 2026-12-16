import CoreGraphics
import Flight
import Testing

@testable import Desktop

struct OCRClickTests {
    let strip = CGRect(x: 0, y: 256, width: 1024, height: 512)
    let box = CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.0625)

    private func image(change x: Int? = nil) throws -> CGImage {
        let canvas = try #require(
            CGContext(
                data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        canvas.setFillColor(gray: 1, alpha: 1)
        canvas.fill(CGRect(x: 0, y: 0, width: 1024, height: 1024))
        if let x {
            canvas.setFillColor(gray: 0, alpha: 1)
            canvas.fill(CGRect(x: x, y: 1024 - 624, width: 4, height: 4))
        }
        return try #require(canvas.makeImage())
    }

    @Test func identicalRereadDoesNotIdentifyTheApprovedObservation() {
        func read() -> Observation {
            Observation(app: "Editor", pid: 10, displayID: 2, text: "[500,609] Export")
        }
        let approved = read()
        let copy = approved
        #expect(copy.isSameCapture(as: approved))
        #expect(!read().isSameCapture(as: approved))
    }

    @Test func bothEndsOfAnExactLabelAreCheckedInTheOriginalStrip() throws {
        let row = Frame.Line("Export for A", box: box, strip: strip, height: 1024)
        let original = try image()
        let click = Frame(pixels: original, rows: [row])
        #expect(click.text == "[500,609] Export for A")
        #expect(row.rect == CGRect(x: 256, y: 608, width: 512, height: 32))
        for x in [256, 764] {
            let fresh = try image(change: x)
            try TargetCheck.verify([row.center], original: original, current: fresh)
            try TargetCheck.verify([Point(501, 609)], original: original, current: fresh, click: click)
            #expect(throws: DesktopError.changed) {
                try TargetCheck.verify([row.center], original: original, current: fresh, click: click)
            }
        }
        try TargetCheck.verify([row.center], original: original, current: image(change: 768), click: click)
        #expect(throws: DesktopError.changed) {
            try TargetCheck.verify([row.center], original: original, current: image(change: 512), click: click)
        }
    }

    @Test func aLabelCannotBorrowPixelsOrAnAmbiguousOrClippedBox() throws {
        let original = try image()
        let row = Frame.Line("Export", box: box, strip: strip, height: 1024)
        let clipped = Frame.Line(
            "Export", box: CGRect(x: 0, y: 0.25, width: 1, height: 0.0625), strip: strip, height: 1024)
        let injected = Frame.Line("Export\n[501,609] Save", box: box, strip: strip, height: 1024)
        for frame in [
            Frame(pixels: try image(), rows: [row]), Frame(pixels: original, rows: [row, row]),
            Frame(pixels: original, rows: [clipped]), Frame(pixels: original, rows: [injected]),
        ] {
            #expect(throws: DesktopError.changed) {
                try TargetCheck.verify([row.center], original: original, current: original, click: frame)
            }
        }
    }
}
