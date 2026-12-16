import CoreGraphics
import Flight
import Foundation
import ImageIO

/// Compare only the affected controls. Motion elsewhere (e.g. a clock or video)
/// should not invalidate a still-visible button. The final check uses raw pixels.
enum TargetCheck {
    static func verify(_ points: [Point], original: CGImage, current: CGImage, click: Frame? = nil) throws {
        guard !points.isEmpty, original.width == current.width, original.height == current.height else {
            #if FIELD_DIAGNOSTICS
                print(
                    "Field geometry \(original.width)x\(original.height) vs \(current.width)x\(current.height)")
            #endif
            throw DesktopError.changed
        }
        let bounds = CGRect(x: 0, y: 0, width: original.width, height: original.height)
        func compare(_ rect: CGRect, line: Bool = false) throws {
            let before = try pixels(original, rect: rect)
            let after = try pixels(current, rect: rect)
            // Tolerate isolated noise and tiny color-management differences,
            // but stop for changed lettering, a moved control or a new dialog.
            let count = before.count / 4
            // A long line must not dilute a single changed glyph.
            let allowance = line ? 2 : max(2, count / 800)
            var changed = 0
            var total = 0
            for offset in stride(from: 0, to: before.count, by: 4) {
                var delta = 0
                for channel in offset..<(offset + 3) {
                    delta = max(delta, abs(Int(before[channel]) - Int(after[channel])))
                }
                if delta > 15 { changed += 1 }
                total += delta
            }
            #if FIELD_DIAGNOSTICS
                print(
                    "Field comparison. Strong differences \(changed)/\(count), allowed \(allowance). "
                        + "Total \(total), allowed \(count * 4).")
            #endif
            if changed > allowance || total > count * 4 { throw DesktopError.changed }
        }

        for point in points {
            guard (0...1000).contains(point.x), (0...1000).contains(point.y) else {
                throw DesktopError.coordinate
            }
            let x = min(original.width - 1, point.x * original.width / 1000)
            let y = min(original.height - 1, point.y * original.height / 1000)
            let rect = CGRect(x: x - 52, y: y - 30, width: 104, height: 60).intersection(bounds)
            try compare(rect)
        }
        guard let click else { return }
        guard click.pixels === original, points.count == 1,
            // A newline could advertise a coordinate that has no actual OCR box.
            !click.rows.contains(where: { $0.text.utf8.contains(10) })
        else { throw DesktopError.changed }
        let rows = click.rows.filter { $0.center == points[0] }
        // A generic coordinate need not identify a row. Never pick a nearby one.
        guard let row = rows.first else { return }
        guard rows.count == 1, !row.rect.isNull, bounds.contains(row.rect) else { throw DesktopError.changed }
        try compare(row.rect, line: true)
    }

    private static func pixels(_ image: CGImage, rect: CGRect) throws -> [UInt8] {
        guard let patch = image.cropping(to: rect), let space = CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(
                data: nil, width: patch.width, height: patch.height, bitsPerComponent: 8,
                bytesPerRow: patch.width * 4, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
            let bytes = context.data?.assumingMemoryBound(to: UInt8.self)
        else { throw DesktopError.changed }
        context.draw(patch, in: CGRect(origin: .zero, size: rect.size))
        return Array(UnsafeBufferPointer(start: bytes, count: patch.width * patch.height * 4))
    }
}

extension TargetCheck {
    /// An extra check before approval. The provider saw a smaller, lossy
    /// version, so compare local color and edges on a common lower-resolution
    /// grid. No JPEG from this path ever becomes a raw click reference.
    static func verifyLive(_ points: [Point], live: Data, current: Data) throws {
        guard (1...2).contains(points.count) else { throw DesktopError.changed }
        try compareLive(points, live: live, current: current)
    }

    /// At most six marks with up to three reference points each. Decode once for the group.
    static func verifyLiveDrawing(_ points: [Point], live: Data, current: Data) throws {
        guard (1...18).contains(points.count) else { throw DesktopError.changed }
        try compareLive(points, live: live, current: current)
    }

    private static func compareLive(_ points: [Point], live: Data, current: Data) throws {
        let before = try decode(live, maxBytes: 1_000_000, maxDimension: 900)
        let after = try decode(current, maxBytes: 5_000_000, maxDimension: 1920)
        // Allow integer rounding of the smaller capture's aspect ratio.
        guard
            abs(before.width * after.height - after.width * before.height)
                <= 2 * max(after.width, after.height)
        else { throw DesktopError.changed }
        let grid = CGRect(
            x: 0, y: 0, width: min(before.width, after.width) / 2,
            height: min(before.height, after.height) / 2)
        for point in points {
            guard (0...1000).contains(point.x), (0...1000).contains(point.y)
            else { throw DesktopError.coordinate }
            let x = (CGFloat(point.x) * grid.width / 1000).rounded()
            let y = (CGFloat(point.y) * grid.height / 1000).rounded()
            let area = CGRect(x: x - 26, y: y - 15, width: 52, height: 30).intersection(grid)
            let lhs = try sample(before, grid: grid, area: area)
            let rhs = try sample(after, grid: grid, area: area)
            try verifySample(lhs, rhs, width: Int(area.width))
        }
    }

    private static func verifySample(_ before: [UInt8], _ after: [UInt8], width: Int) throws {
        let count = before.count / 4
        let height = count / width
        // JPEG subsamples chroma, producing isolated color fringes on
        // lettering. Keep a raw RGB budget. For individual edges compare a
        // 3x3 weighted neighborhood to retain shape and label changes.
        var total = 0
        var deltas = [SIMD3<Float>]()
        deltas.reserveCapacity(count)
        for offset in stride(from: 0, to: before.count, by: 4) {
            let red = Int(before[offset]) - Int(after[offset])
            let green = Int(before[offset + 1]) - Int(after[offset + 1])
            let blue = Int(before[offset + 2]) - Int(after[offset + 2])
            total += max(abs(red), abs(green), abs(blue))
            guard total <= count * 10 else { throw DesktopError.changed }
            deltas.append(SIMD3(Float(red), Float(green), Float(blue)))
        }
        var strong = 0
        for index in 0..<count {
            let row = index / width
            let column = index % width
            var difference = SIMD3<Float>.zero
            for dy in -1...1 {
                let y = max(0, min(height - 1, row + dy))
                for dx in -1...1 {
                    let x = max(0, min(width - 1, column + dx))
                    let weightX: Float = dx == 0 ? 2 : 1
                    let weightY: Float = dy == 0 ? 2 : 1
                    let neighbor: SIMD3<Float> = deltas[y * width + x]
                    difference += neighbor * (weightX * weightY)
                }
            }
            difference /= 16
            let luma = difference.x * 0.2126 + difference.y * 0.7152 + difference.z * 0.0722
            if abs(luma) > 24 || max(abs(difference.x), abs(difference.y), abs(difference.z)) > 45 {
                strong += 1
            }
            guard strong <= max(3, count / 240) else { throw DesktopError.changed }
        }
    }

    private static func decode(_ bytes: Data, maxBytes: Int, maxDimension: Int) throws -> CGImage {
        guard !bytes.isEmpty, bytes.count <= maxBytes,
            let source = CGImageSourceCreateWithData(bytes as CFData, nil),
            CGImageSourceGetType(source) as String? == "public.jpeg",
            CGImageSourceGetCount(source) == 1, CGImageSourceGetStatus(source) == .statusComplete,
            let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let width = info[kCGImagePropertyPixelWidth] as? Int, (64...maxDimension).contains(width),
            let height = info[kCGImagePropertyPixelHeight] as? Int, (64...maxDimension).contains(height),
            (info[kCGImagePropertyOrientation] as? Int ?? 1) == 1,
            let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
            image.width == width, image.height == height
        else { throw DesktopError.changed }
        return image
    }

    /// Average exactly the same normalized rectangle in both images. The
    /// system resampler can shift a high-contrast edge when the source has
    /// an odd dimension. Compute integer area weights in the small patch.
    private static func sample(_ image: CGImage, grid: CGRect, area: CGRect) throws -> [UInt8] {
        let gw = Int(grid.width)
        let gh = Int(grid.height)
        let w = image.width
        let h = image.height
        let left = Int(area.minX) * w / gw
        let top = Int(area.minY) * h / gh
        let right = (Int(area.maxX) * w + gw - 1) / gw
        let bottom = (Int(area.maxY) * h + gh - 1) / gh
        let rect = CGRect(x: left, y: top, width: right - left, height: bottom - top)
        let bytes = try pixels(image, rect: rect)
        guard bytes.count == (right - left) * (bottom - top) * 4 else { throw DesktopError.changed }
        var result = [UInt8]()
        result.reserveCapacity(Int(area.width) * Int(area.height) * 4)
        let weight = w * h
        for row in Int(area.minY)..<Int(area.maxY) {
            let y0 = row * h
            let y1 = y0 + h
            for column in Int(area.minX)..<Int(area.maxX) {
                let x0 = column * w
                let x1 = x0 + w
                var r = weight / 2
                var g = r
                var b = r
                for y in (y0 / gh)..<((y1 + gh - 1) / gh) {
                    let wy = min(y1, (y + 1) * gh) - max(y0, y * gh)
                    for x in (x0 / gw)..<((x1 + gw - 1) / gw) {
                        let wx = min(x1, (x + 1) * gw) - max(x0, x * gw)
                        let offset = ((y - top) * (right - left) + x - left) * 4
                        let coverage = wx * wy
                        r += Int(bytes[offset]) * coverage
                        g += Int(bytes[offset + 1]) * coverage
                        b += Int(bytes[offset + 2]) * coverage
                    }
                }
                result.append(UInt8(r / weight))
                result.append(UInt8(g / weight))
                result.append(UInt8(b / weight))
                result.append(255)
            }
        }
        return result
    }
}
