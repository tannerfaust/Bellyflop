import SwiftUI

extension Color {
    static let ink = Color(red: 0.106, green: 0.11, blue: 0.106)
    static let paper = Color(red: 0.989, green: 0.987, blue: 0.979)
    static let slate = Color(red: 0.305, green: 0.335, blue: 0.35)
    static let vermilion = Color(red: 0.965, green: 0.335, blue: 0.175)
    static let sky = Color(red: 0.48, green: 0.87, blue: 1)
}

extension ColorScheme {
    var strong: Color { self == .dark ? .paper : .ink }
    var reversed: Color { self == .dark ? .ink : .white }
    var panel: Color { self == .dark ? Color(white: 0.135) : .paper }
    var detail: Color { self == .dark ? Color(white: 0.76) : Color(white: 0.345) }
    var notice: Color {
        self == .dark ? Color(red: 1, green: 0.64, blue: 0.45) : Color(red: 0.65, green: 0.2, blue: 0.075)
    }
}

struct Dive: View {
    var onTile = false
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        Canvas { context, size in
            context.scaleBy(x: size.width / 100, y: size.height / 100)
            func stroke(_ pairs: [(Double, Double)], _ width: CGFloat, _ color: Color) {
                var line = Path()
                line.addLines(pairs.map { CGPoint(x: $0.0, y: $0.1) })
                context.stroke(
                    line, with: .color(color),
                    style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
            }
            let white: Color = onTile ? .paper : scheme.strong
            stroke([(9, 20), (21, 41), (68, 57), (92, 59)], 13, white)
            stroke([(5, 49), (23, 53), (42, 49)], 11, white)
            stroke([(34, 46), (53, 52)], 18, white)
            context.fill(
                Path(ellipseIn: CGRect(x: 63, y: 17, width: 27, height: 27)),
                with: .color(.vermilion))
            var wave = Path()
            wave.move(to: CGPoint(x: 6, y: 84))
            for i in 0..<4 {
                let x = 6.0 + 22 * Double(i)
                wave.addCurve(
                    to: CGPoint(x: x + 22, y: 84), control1: CGPoint(x: x + 8, y: 90),
                    control2: CGPoint(x: x + 14, y: 78))
            }
            context.stroke(
                wave, with: .color(white.opacity(0.64)), style: StrokeStyle(lineWidth: 7, lineCap: .round)
            )
        }.accessibilityHidden(true)
    }
}

/// Screen-printed pool poster, scaled from a 600 × 180 grid.
struct PoolArt: View {
    var body: some View {
        Canvas { ctx, size in
            ctx.scaleBy(x: size.width / 600, y: size.height / 180)
            func shape(_ vertices: [(Double, Double)], _ color: Color) {
                var path = Path()
                path.addLines(vertices.map { CGPoint(x: $0.0, y: $0.1) })
                path.closeSubpath()
                ctx.fill(path, with: .color(color))
            }
            func line(_ vertices: [(Double, Double)], _ width: CGFloat, _ color: Color) {
                var path = Path()
                path.addLines(vertices.map { CGPoint(x: $0.0, y: $0.1) })
                ctx.stroke(
                    path, with: .color(color),
                    style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
            }
            func disk(_ x: Double, _ y: Double, _ radius: Double, _ color: Color) {
                ctx.fill(
                    Path(
                        ellipseIn: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2)),
                    with: .color(color))
            }
            let tile = Color(red: 0.865, green: 0.866, blue: 0.842)
            let deep = Color.ink
            shape([(0, 0), (600, 0), (600, 180), (0, 180)], tile)
            disk(488, 54, 32, .vermilion)
            // Tile joints converge toward the horizon.
            shape([(0, 124), (600, 124), (600, 180), (0, 180)], .slate)
            for i in -8...8 {
                line([(300 + Double(i) * 54, 124), (300 + Double(i) * 105, 180)], 0.7, .white.opacity(0.22))
            }
            for y in [130.0, 140, 156, 179] {
                line([(0, y), (600, y)], 0.6, .white.opacity(0.25))
            }
            for i in 0..<15 {
                let x = Double(i) * 46 - 12
                line([(x, 145), (x + 25, 145)], 3, i % 3 == 0 ? deep : .paper)
            }
            // Springboard and rail.
            shape([(0, 52), (167, 52), (171, 59), (0, 59)], deep)
            shape([(0, 59), (70, 59), (22, 124), (0, 124)], .slate)
            shape([(0, 59), (70, 59), (57, 77), (0, 77)], deep)
            var rail = Path()
            rail.move(to: CGPoint(x: 0, y: 23))
            rail.addLine(to: CGPoint(x: 67, y: 23))
            rail.addQuadCurve(to: CGPoint(x: 84, y: 40), control: CGPoint(x: 84, y: 23))
            rail.addLine(to: CGPoint(x: 84, y: 52))
            ctx.stroke(rail, with: .color(.white), lineWidth: 4)
            line([(37, 23), (37, 52)], 4, .white)
            line([(119, 66), (166, 66)], 1.5, .white)
            // Diver and motion lines.
            line([(227, 29), (252, 53), (300, 72), (348, 81), (383, 79)], 14, deep)
            line([(219, 62), (250, 69), (292, 68)], 12, deep)
            line([(275, 63), (313, 76)], 22, deep)
            line([(272, 62), (281, 65)], 23, .slate)
            disk(342, 53, 15, deep)
            var cap = Path()
            cap.addArc(
                center: CGPoint(x: 342, y: 53), radius: 15.5, startAngle: .degrees(175),
                endAngle: .degrees(365), clockwise: false)
            ctx.fill(cap, with: .color(.white))
            line([(345, 53), (357, 56)], 4, .slate)
            line([(195, 29), (205, 29)], 2, .white)
            line([(181, 42), (215, 42)], 2, .white)
            line([(223, 87), (248, 87)], 2, .white)
            line([(396, 89), (400, 94)], 2.5, .slate)
            line([(412, 83), (422, 85)], 2.5, .slate)
            line([(400, 70), (407, 68)], 2.5, .slate)
            for x in [259.0, 328, 365] { line([(x, 162), (x + 27, 162)], 2, tile) }
            // Pool ladder.
            for x in [536.0, 567] {
                var rail = Path()
                rail.move(to: CGPoint(x: x, y: 124))
                rail.addLine(to: CGPoint(x: x, y: 108))
                rail.addCurve(
                    to: CGPoint(x: x + 17, y: 108), control1: CGPoint(x: x, y: 94),
                    control2: CGPoint(x: x + 17, y: 94))
                rail.addLine(to: CGPoint(x: x + 17, y: 152))
                ctx.stroke(rail, with: .color(.white), lineWidth: 3)
            }
            for y in [127.0, 138, 149] { line([(553, y), (584, y)], 2, .white) }
        }
        .aspectRatio(600 / 180, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityHidden(true)
    }
}

struct PanelButton: View {
    let icon: String
    let hint: String
    var color: Color? = nil
    @Environment(\.colorScheme) private var scheme
    let action: () -> Void
    @State private var hovering = false
    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 14, weight: .medium))
                .frame(width: 27, height: 27).foregroundStyle(color ?? scheme.detail)
                .background(scheme.strong.opacity(hovering ? 0.085 : 0), in: Circle())
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hovering = $0 }.help(hint).accessibilityLabel(hint)
    }
}

struct Primary: ButtonStyle {
    var compact = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: compact ? 12 : 13, weight: .semibold))
            .foregroundStyle(scheme.reversed).padding(.horizontal, compact ? 12 : 16)
            .frame(height: compact ? 28 : 36)
            .background(scheme.strong, in: RoundedRectangle(cornerRadius: compact ? 8 : 10, style: .continuous))
            .opacity(enabled ? (configuration.isPressed ? 0.75 : 1) : 0.4)
    }
}

struct InlineAction: ButtonStyle {
    @Environment(\.colorScheme) private var scheme
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.label
            Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold))
        }
        .foregroundStyle(scheme.strong).fontWeight(.medium)
        .opacity(configuration.isPressed ? 0.55 : 1)
        .contentShape(Rectangle())
    }
}
