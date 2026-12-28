import Foundation

/// The moving lines that show your voice: a stream of air that ripples while
/// you speak, draws together while the text is made, and lies still otherwise.
public enum Windline {
    public static let lineCount = 7

    public enum Flow: Equatable, Sendable {
        case still
        /// `level` is the voice, 0 to 1, at this place on the line.
        case voice(level: Double)
        case settling
    }

    /// Height of a line at `x`, both as a fraction of the drawing's size.
    /// Zero is the middle. The result always stays inside -0.5...0.5.
    public static func offset(line: Int, x: Double, time: Double, flow: Flow) -> Double {
        let place = Double(line) / Double(lineCount - 1) - 0.5
        let phase = Double(line)
        // Movement fades out at both ends, so the lines enter and leave calmly.
        let fade = pow(max(0, sin(.pi * min(max(x, 0), 1))), 1.4)
        var level = 0.0, pull = 1.0
        switch flow {
        case .still: break
        case let .voice(value): level = min(max(value, 0), 1)
        case .settling:
            let knot = (time * 0.6).truncatingRemainder(dividingBy: 1.3)
            pull = min(1, 0.25 + 0.75 * abs(x - knot))
        }
        let spread = place * 0.3 * pull * (1 + 0.9 * level * fade)
        let drift = 0.05 * sin(x * 7 - time * 1.6 + phase * 0.55)
        let ripple = 0.16 * level * sin(x * 15 - time * 3.1 + phase * 0.9)
        return spread + (drift + ripple) * fade
    }

    /// The lines nearest the middle are the strongest.
    public static func opacity(line: Int) -> Double {
        0.9 - 1.2 * abs(Double(line) / Double(lineCount - 1) - 0.5)
    }

    /// The voice level at `x`, read from a history whose newest reading is on
    /// the right. `progress` (0 to 1) is how far the time has moved on towards
    /// the next reading, so the history glides and doesn't jump.
    public static func level(in history: [Double], x: Double, progress: Double) -> Double {
        guard let last = history.indices.last else { return 0 }
        let position = min(max(x, 0), 1) * Double(last) - (1 - min(max(progress, 0), 1))
        guard position > 0 else { return history[0] }
        let i = Int(position)
        guard i < last else { return history[last] }
        let fraction = position - Double(i)
        return history[i] * (1 - fraction) + history[i + 1] * fraction
    }
}
