import Foundation

/// Turns microphone loudness into bar heights for the recording pill.
///
/// Each new reading enters on the right and the older ones scroll left, so
/// the bars draw a short history of your voice. Heights rise at once and
/// fall gently, the way a VU meter moves.
public struct LevelMeter: Sendable {
    /// Quieter than this reads as silence (room noise).
    public static let floorDB: Float = -55
    /// Louder than this fills the bar.
    public static let ceilingDB: Float = -12

    public let count: Int
    public private(set) var heights: [Double]
    private var smoothed: Double = 0

    public init(count: Int = 7) {
        self.count = count
        heights = Array(repeating: 0, count: count)
    }

    /// Root mean square of a block of samples.
    public static func rms(_ samples: UnsafeBufferPointer<Float>) -> Float {
        guard !samples.isEmpty else { return 0 }
        var sum: Float = 0
        for s in samples { sum += s * s }
        return (sum / Float(samples.count)).squareRoot()
    }

    /// Map an RMS value to 0...1 on a decibel scale.
    public static func normalized(rms: Float) -> Double {
        guard rms > 0 else { return 0 }
        let db = 20 * log10(rms)
        let x = (db - floorDB) / (ceilingDB - floorDB)
        return Double(min(max(x, 0), 1))
    }

    /// Add one reading. Fast attack, slow release.
    public mutating func push(rms: Float) {
        let level = Self.normalized(rms: rms)
        smoothed = level > smoothed ? level : smoothed * 0.6 + level * 0.4
        heights.removeFirst()
        heights.append(smoothed)
    }

    public mutating func reset() {
        smoothed = 0
        heights = Array(repeating: 0, count: count)
    }
}
