import Foundation

/// The deterministic rules for "is there a better model I can switch to?".
public struct RadarPolicy: Equatable, Sendable {
    public var language = "en"
    public var engineVersion = "0.6.0"
    public var maxBytes = RadarSizeLimit.standard.maxBytes
    public var allowedLicenses: Set<String> = ["Apache-2.0", "MIT", "CC-BY-4.0"]
    /// Average WER must drop by at least this many points...
    public var minAbsoluteGain = 0.50
    /// ...and by at least this fraction of the current WER.
    public var minRelativeGain = 0.08
    /// The candidate must be better on at least this many of the datasets.
    public var minSetWins = 6
    /// Noisy and accented sets may not get worse by more than this.
    public var maxGuardRegression = 0.50

    // A faster or smaller model counts too, if it is about as accurate.
    /// Average WER may be higher by at most this many points.
    public var maxAccuracyLoss = 0.15
    /// Faster: at most this fraction of the current time on the same Mac...
    public var maxTimeRatio = 0.67
    /// ...and at least this much quicker on the 11 second clip, or nobody would notice.
    public var minTimeSavedMs = 100.0
    /// ...and at most this many times the size. Together with `maxSlowdownRatio`
    /// this keeps suggestions from leading in a circle: each one gains more than it gives up.
    public var maxGrowthRatio = 1.25
    /// Smaller: at most this fraction of the current file...
    public var maxSizeRatio = 0.67
    /// ...and at least this many bytes less.
    public var minBytesSaved: Int64 = 200_000_000
    /// A smaller model may take at most this many times as long.
    public var maxSlowdownRatio = 1.25

    public init(sizeLimit: RadarSizeLimit = .standard) {
        maxBytes = sizeLimit.maxBytes
    }
}

/// The main thing a suggested model does better than the current one.
public enum RadarReason: Equatable, Sendable {
    case moreAccurate, faster, smaller
}

public struct RadarCandidate: Equatable, Sendable {
    public var model: CatalogModel
    public var reason = RadarReason.moreAccurate
    public var averageWER: Double
    /// Points of average WER saved versus the current model. Can be just below
    /// zero for a faster or smaller model.
    public var gain: Double
    public var setWins: Int
    public var setCount: Int
    /// Bytes saved versus the current model's file. Negative when it is larger.
    public var bytesSaved: Int64 = 0
    /// How many times as fast as the current model, when one Mac ran both.
    public var timesFaster: Double?
}

public struct RadarResult: Equatable, Sendable {
    /// Runnable upgrades that pass every rule, best first. No other one
    /// beats them on accuracy, speed on a Mac and size together (the Pareto frontier).
    public var upgrades: [RadarCandidate]
    /// Models that would be in `upgrades` if the size limit allowed them, best first.
    public var overSizeLimit: [RadarCandidate]
    /// Leaderboard IDs of open models that would pass on accuracy but have no
    /// runnable artifact yet. Cloud services are left out: they can never run here.
    public var waitingOnRuntime: [String]

    public static let none = RadarResult(upgrades: [], overSizeLimit: [], waitingOnRuntime: [])
}

public enum RadarScorer {
    /// Compare every entry against the active model, within one manifest only.
    public static func evaluate(manifest: RadarManifest, activeRuntimeID: String, speeds: MacSpeeds = .init(),
                                policy: RadarPolicy = .init()) -> RadarResult {
        guard let current = manifest.entry(runtimeID: activeRuntimeID),
              let currentModel = current.runtime,
              let currentScores = completeScores(current, sets: manifest.datasets) else { return .none }

        var better: [RadarCandidate] = []
        var waiting: [String] = []
        for entry in manifest.models where entry.runtime?.id != activeRuntimeID {
            guard let scores = completeScores(entry, sets: manifest.datasets) else { continue }
            let win = accuracyWin(scores, over: currentScores, entry: entry, current: current,
                                  manifest: manifest, policy: policy)
            guard let model = entry.runtime else {
                if win != nil, !entry.isCloudOnly, entry.leaderboardId != current.leaderboardId {
                    waiting.append(entry.leaderboardId)
                }
                continue
            }
            let times = speeds.times(model.id, currentModel.id)
            let reason: RadarReason
            if win != nil {
                reason = .moreAccurate
            } else if aboutAsAccurate(scores, as: currentScores, entry: entry, current: current,
                                      manifest: manifest, policy: policy),
                      let other = costWin(model, over: currentModel, times: times, policy: policy) {
                reason = other
            } else {
                continue
            }
            guard model.languages.contains(policy.language),
                  policy.allowedLicenses.contains(model.license),
                  model.canRun(ggufVersion: policy.engineVersion) else { continue }
            better.append(RadarCandidate(
                model: model, reason: reason, averageWER: entry.averageWER,
                gain: round3(current.averageWER - entry.averageWER),
                setWins: manifest.datasets.filter { scores[$0]! < currentScores[$0]! }.count,
                setCount: manifest.datasets.count,
                bytesSaved: currentModel.bytes - model.bytes,
                timesFaster: times.map { $0.b / $0.a }))
        }
        // A model over the limit is larger than every one under it, so it never pushes one off the front.
        let front = paretoFront(better, speeds: speeds)
        // The limit is for downloads that need more room than the current model does.
        let fits = { (c: RadarCandidate) in c.model.bytes <= policy.maxBytes || c.bytesSaved > 0 }
        return RadarResult(upgrades: front.filter(fits),
                           overSizeLimit: front.filter { !fits($0) },
                           waitingOnRuntime: waiting.sorted())
    }

    /// Does the manifest have the scores of the active model? Without them nothing
    /// can be compared, which is not the same as "no better model".
    public static func canCompare(manifest: RadarManifest, activeRuntimeID: String) -> Bool {
        manifest.entry(runtimeID: activeRuntimeID).map { completeScores($0, sets: manifest.datasets) != nil } ?? false
    }

    private static func completeScores(_ entry: RadarManifest.Entry, sets: [String]) -> [String: Double]? {
        guard !sets.isEmpty, (0...100).contains(entry.averageWER) else { return nil }
        var out: [String: Double] = [:]
        for set in sets {
            guard out[set] == nil, let value = entry.scores[set] ?? nil, (0...100).contains(value) else { return nil }
            out[set] = value
        }
        return out
    }

    private static func accuracyWin(_ scores: [String: Double], over currentScores: [String: Double],
                                    entry: RadarManifest.Entry, current: RadarManifest.Entry,
                                    manifest: RadarManifest, policy: RadarPolicy) -> (Double, Int)? {
        let gain = current.averageWER - entry.averageWER
        // Round to avoid 7.04 - 6.54 landing a hair under 0.50.
        let roundedGain = (gain * 1000).rounded() / 1000
        guard roundedGain >= policy.minAbsoluteGain,
              roundedGain >= (policy.minRelativeGain * current.averageWER * 1000).rounded() / 1000 else { return nil }
        let wins = manifest.datasets.filter { scores[$0]! < currentScores[$0]! }.count
        guard wins >= policy.minSetWins else { return nil }
        for set in manifest.guardSets {
            guard let new = scores[set], let old = currentScores[set] else { return nil }
            if ((new - old) * 1000).rounded() / 1000 > policy.maxGuardRegression { return nil }
        }
        return (roundedGain, wins)
    }

    private static func round3(_ value: Double) -> Double { (value * 1000).rounded() / 1000 }

    /// Not clearly worse, on average or on the noisy and accented sets.
    private static func aboutAsAccurate(_ scores: [String: Double], as currentScores: [String: Double],
                                        entry: RadarManifest.Entry, current: RadarManifest.Entry,
                                        manifest: RadarManifest, policy: RadarPolicy) -> Bool {
        guard round3(entry.averageWER - current.averageWER) <= policy.maxAccuracyLoss else { return false }
        return manifest.guardSets.allSatisfy { set in
            guard let new = scores[set], let old = currentScores[set] else { return false }
            return round3(new - old) <= policy.maxGuardRegression
        }
    }

    /// Much faster, or much smaller without being much slower. `times` are for
    /// the candidate and the current model on one Mac.
    private static func costWin(_ model: CatalogModel, over current: CatalogModel,
                                times: (a: Double, b: Double)?, policy: RadarPolicy) -> RadarReason? {
        if let times, times.a <= policy.maxTimeRatio * times.b, times.b - times.a >= policy.minTimeSavedMs,
           Double(model.bytes) <= policy.maxGrowthRatio * Double(current.bytes) {
            return .faster
        }
        guard Double(model.bytes) <= policy.maxSizeRatio * Double(current.bytes),
              current.bytes - model.bytes >= policy.minBytesSaved else { return nil }
        if let times, times.a > policy.maxSlowdownRatio * times.b { return nil }
        return .smaller
    }

    /// Times this close are the same. Repeated runs differ by a few percent.
    private static let speedTolerance = 1.10

    /// Keep candidates that no other candidate beats on WER, size and speed
    /// together. Speed counts only when one Mac ran both models.
    static func paretoFront(_ candidates: [RadarCandidate], speeds: MacSpeeds = .init()) -> [RadarCandidate] {
        candidates.filter { c in
            !candidates.contains { o in
                guard o.model.id != c.model.id, o.averageWER <= c.averageWER,
                      o.model.bytes <= c.model.bytes else { return false }
                let times = speeds.times(o.model.id, c.model.id)
                if let times, times.a > speedTolerance * times.b { return false }
                return o.averageWER < c.averageWER || o.model.bytes < c.model.bytes
                    || times.map { speedTolerance * $0.a < $0.b } ?? false
            }
        }
        .sorted { ($0.averageWER, $0.model.bytes) < ($1.averageWER, $1.model.bytes) }
    }

    /// Semantic version compare on dot-separated integers: is `installed` >= `required`?
    /// A version that doesn't parse (e.g. "0.6.1-rc1") never counts as satisfied.
    public static func versionAtLeast(_ installed: String, _ required: String) -> Bool {
        let parse = { (v: String) -> [Int]? in
            let parts = v.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
            return parts.isEmpty || parts.contains(nil) ? nil : parts.compactMap { $0 }
        }
        guard let a = parse(installed), let b = parse(required) else { return false }
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0, y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return true
    }
}
