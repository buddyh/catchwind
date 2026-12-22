import Foundation

/// Timings for one model on the bundled clips, in milliseconds.
public struct ClipTimings: Equatable, Sendable {
    public var shortClip: [Double] // ~3 s of speech
    public var longClip: [Double]  // ~11 s of speech

    public init(shortClip: [Double], longClip: [Double]) {
        self.shortClip = shortClip
        self.longClip = longClip
    }

    public var shortMedian: Double { ABTiming.median(shortClip) }
    public var longMedian: Double { ABTiming.median(longClip) }
}

/// The local speed check before switching. Leaderboard speed comes from
/// datacenter GPUs, so the candidate is timed on this Mac against the active model.
public enum ABTiming {
    /// The short clip may get at most this much slower.
    public static let maxShortClipSlowdownMs = 150.0
    /// The long clip passes if it stays under this...
    public static let longClipBudgetMs = 400.0
    /// ...or is no more than this many times the active model's time.
    public static let maxLongClipRatio = 1.25

    public struct Verdict: Equatable, Sendable {
        public var shortDeltaMs: Double
        public var longDeltaMs: Double
        /// The speed rule above.
        public var speedOK: Bool
        /// Whether the candidate made no more word errors than the active
        /// model on the user's own recordings. Nil when there are none.
        public var voiceOK: Bool?
        public var passes: Bool { speedOK && voiceOK != false }

        /// Whether this Mac bears out what the model was suggested for. A model
        /// suggested as faster must be faster here too.
        public func confirms(_ reason: RadarReason) -> Bool {
            passes && (reason != .faster || longDeltaMs < 0)
        }
    }

    /// `activeVoice` and `candidateVoice` are the word errors on the user's
    /// recordings; pass both or neither.
    public static func verdict(active: ClipTimings, candidate: ClipTimings,
                               activeVoice: WordErrors? = nil, candidateVoice: WordErrors? = nil) -> Verdict {
        let shortDelta = candidate.shortMedian - active.shortMedian
        let longDelta = candidate.longMedian - active.longMedian
        let shortOK = shortDelta <= maxShortClipSlowdownMs
        let longOK = candidate.longMedian <= longClipBudgetMs
            || candidate.longMedian <= maxLongClipRatio * active.longMedian
        var voiceOK: Bool?
        if let a = activeVoice, let c = candidateVoice, a.words > 0, a.words == c.words {
            voiceOK = c.errors <= a.errors
        }
        return Verdict(shortDeltaMs: shortDelta, longDeltaMs: longDelta, speedOK: shortOK && longOK, voiceOK: voiceOK)
    }

    public static func median(_ values: [Double]) -> Double {
        guard !values.isEmpty else { return .nan }
        let s = values.sorted()
        return s.count.isMultiple(of: 2) ? (s[s.count / 2 - 1] + s[s.count / 2]) / 2 : s[s.count / 2]
    }
}
