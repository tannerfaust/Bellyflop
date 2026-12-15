import CoreGraphics
import Flight

/// Compare only the affected controls. Motion elsewhere (e.g. a clock or video)
/// should not invalidate a still-visible button. Never compare compressed JPEGs.
enum TargetCheck {
    static func verify(_ points: [Point], original: CGImage, current: CGImage) throws {
        guard !points.isEmpty, original.width == current.width, original.height == current.height else {
            throw DesktopError.changed
        }
        let bounds = CGRect(x: 0, y: 0, width: original.width, height: original.height)
        for point in points {
            guard (0...1000).contains(point.x), (0...1000).contains(point.y) else {
                throw DesktopError.coordinate
            }
            let x = min(original.width - 1, point.x * original.width / 1000)
            let y = min(original.height - 1, point.y * original.height / 1000)
            let rect = CGRect(x: x - 52, y: y - 30, width: 104, height: 60).intersection(bounds)
            let before = try pixels(original, rect: rect)
            let after = try pixels(current, rect: rect)
            // Tolerate isolated noise and tiny color-management differences,
            // but stop for changed lettering, a moved control or a new dialog.
            let count = before.count / 4
            let allowance = max(2, count / 800)
            var changed = 0
            var total = 0
            for offset in stride(from: 0, to: before.count, by: 4) {
                var delta = 0
                for channel in offset..<(offset + 3) {
                    delta = max(delta, abs(Int(before[channel]) - Int(after[channel])))
                }
                if delta > 15 { changed += 1 }
                total += delta
                if changed > allowance || total > count * 4 { throw DesktopError.changed }
            }
        }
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
