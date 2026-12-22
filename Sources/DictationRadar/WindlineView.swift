import DictationCore
import Observation
import SwiftUI

/// The last few seconds of the microphone's loudness, shared by every view that shows it.
@MainActor
@Observable
final class VoiceLevels {
    private(set) var history: [Double]
    private(set) var lastReading = Date.distantPast
    private var meter: LevelMeter
    /// The recorder delivers about 10 readings a second.
    static let interval = 0.1

    init() {
        let meter = LevelMeter(count: 24)
        self.meter = meter
        history = meter.heights
    }

    func push(rms: Float) {
        meter.push(rms: rms)
        history = meter.heights
        lastReading = Date()
    }

    func reset() {
        meter.reset()
        history = meter.heights
    }
}

/// Catchwind's signature drawing. It moves only while you dictate.
struct WindlineView: View {
    enum Mode { case still, voice, settling }

    var mode: Mode
    var levels: VoiceLevels?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: mode == .still || reduceMotion)) { context in
            // With Reduce Motion the lines still answer the voice, but nothing drifts.
            let date = context.date
            let history = levels?.history ?? []
            let progress = reduceMotion ? 1 : date.timeIntervalSince(levels?.lastReading ?? .distantPast) / VoiceLevels.interval
            Canvas { canvas, size in
                draw(in: canvas, size: size, history: history, progress: progress,
                     time: mode == .still || reduceMotion ? 4 : date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 10_000))
            }
        }
        .accessibilityHidden(true)
    }

    private func draw(in canvas: GraphicsContext, size: CGSize, history: [Double], progress: Double, time: Double) {
        for line in 0..<Windline.lineCount {
            var path = Path()
            for px in stride(from: 0, through: size.width + 3, by: 3) {
                let x = px / max(size.width, 1)
                let flow: Windline.Flow = switch mode {
                case .still: .still
                case .voice: .voice(level: Windline.level(in: history, x: x, progress: progress))
                case .settling: .settling
                }
                let y = size.height * (0.5 + Windline.offset(line: line, x: x, time: time, flow: flow))
                if px == 0 { path.move(to: CGPoint(x: px, y: y)) } else { path.addLine(to: CGPoint(x: px, y: y)) }
            }
            canvas.stroke(path, with: .color(.wind.opacity(Windline.opacity(line: line))), lineWidth: 1.2)
        }
    }
}
