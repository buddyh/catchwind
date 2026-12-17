import SwiftUI

/// A point on the radar scope. Angle in degrees, clockwise from 12 o'clock;
/// distance from 0 (center) to 1 (edge).
struct RadarBlip: Hashable {
    var angle: Double
    var distance: Double
    /// Bright for a suggestion you can act on, dim for one that can't run yet.
    var bright: Bool
}

/// The radar's signature graphic: rings, a sweep, and a blip for each model
/// that beats the one you use. The sweep turns only while a check runs.
struct RadarScope: View {
    var sweeping: Bool
    var blips: [RadarBlip]
    var color: Color = .radar

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Where the sweep rests when it isn't turning: up and to the right.
    private static let restingAngle = 52.0
    private static let secondsPerTurn = 2.4

    var body: some View {
        Group {
            if sweeping && !reduceMotion {
                TimelineView(.animation) { context in
                    let t = context.date.timeIntervalSinceReferenceDate
                    let angle = (t / Self.secondsPerTurn).truncatingRemainder(dividingBy: 1) * 360
                    scope(sweep: angle)
                }
            } else {
                scope(sweep: Self.restingAngle)
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityElement()
        .accessibilityLabel(sweeping ? "Radar, checking" : "Radar")
    }

    private func scope(sweep: Double) -> some View {
        Canvas { context, size in
            let radius = min(size.width, size.height) / 2
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let disc = Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius,
                                              width: radius * 2, height: radius * 2))

            // Face.
            context.fill(disc, with: .radialGradient(
                Gradient(colors: [color.opacity(0.16), color.opacity(0.05)]),
                center: center, startRadius: 0, endRadius: radius))

            // Rings and crosshair.
            for fraction in [1.0 / 3, 2.0 / 3] {
                let r = radius * fraction
                context.stroke(Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)),
                               with: .color(color.opacity(0.28)), lineWidth: 0.75)
            }
            var cross = Path()
            cross.move(to: CGPoint(x: center.x - radius, y: center.y))
            cross.addLine(to: CGPoint(x: center.x + radius, y: center.y))
            cross.move(to: CGPoint(x: center.x, y: center.y - radius))
            cross.addLine(to: CGPoint(x: center.x, y: center.y + radius))
            context.stroke(cross, with: .color(color.opacity(0.16)), lineWidth: 0.75)

            // Sweep: a fading wedge behind a bright leading edge.
            let wedge = 70.0
            var trail = Path()
            trail.move(to: center)
            trail.addArc(center: center, radius: radius,
                         startAngle: .degrees(sweep - wedge - 90), endAngle: .degrees(sweep - 90), clockwise: false)
            trail.closeSubpath()
            context.fill(trail, with: .conicGradient(
                Gradient(stops: [
                    .init(color: color.opacity(0), location: 0),
                    .init(color: color.opacity(0.42), location: wedge / 360),
                    .init(color: color.opacity(0), location: wedge / 360 + 0.0001),
                ]),
                center: center, angle: .degrees(sweep - wedge - 90)))
            var edge = Path()
            edge.move(to: center)
            edge.addLine(to: point(center, radius, sweep))
            context.stroke(edge, with: .color(color.opacity(0.9)), style: StrokeStyle(lineWidth: 1.25, lineCap: .round))

            // Blips. While sweeping, each one flares as the edge passes it.
            for blip in blips {
                let p = point(center, radius * blip.distance, blip.angle)
                let behind = (sweep - blip.angle).truncatingRemainder(dividingBy: 360)
                let since = behind < 0 ? behind + 360 : behind
                let glow = sweeping ? max(0.35, 1 - since / 300) : 1
                let base = blip.bright ? 1.0 : 0.45
                let core = blip.bright ? radius * 0.085 : radius * 0.06
                let halo = core * 2.6
                context.fill(Path(ellipseIn: CGRect(x: p.x - halo, y: p.y - halo, width: halo * 2, height: halo * 2)),
                             with: .color(color.opacity(0.22 * base * glow)))
                context.fill(Path(ellipseIn: CGRect(x: p.x - core, y: p.y - core, width: core * 2, height: core * 2)),
                             with: .color(color.opacity(base * glow)))
            }

            // Rim and hub.
            context.stroke(disc, with: .color(color.opacity(0.45)), lineWidth: 1)
            let hub = radius * 0.05
            context.fill(Path(ellipseIn: CGRect(x: center.x - hub, y: center.y - hub, width: hub * 2, height: hub * 2)),
                         with: .color(color))
        }
    }

    private func point(_ center: CGPoint, _ distance: Double, _ degrees: Double) -> CGPoint {
        let radians = (degrees - 90) * .pi / 180
        return CGPoint(x: center.x + cos(radians) * distance, y: center.y + sin(radians) * distance)
    }
}
