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

    public init(sizeLimit: RadarSizeLimit = .standard) {
        maxBytes = sizeLimit.maxBytes
    }
}

public struct RadarCandidate: Equatable, Sendable {
    public var model: CatalogModel
    public var averageWER: Double
    /// Points of average WER saved versus the current model.
    public var gain: Double
    public var setWins: Int
    public var setCount: Int
}

public struct RadarResult: Equatable, Sendable {
    /// Runnable upgrades that pass every rule, best first, Pareto-filtered on WER and size.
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
    public static func evaluate(manifest: RadarManifest, activeRuntimeID: String, policy: RadarPolicy = .init()) -> RadarResult {
        guard let current = manifest.entry(runtimeID: activeRuntimeID),
              let currentScores = completeScores(current, sets: manifest.datasets) else { return .none }

        var better: [RadarCandidate] = []
        var waiting: [String] = []
        for entry in manifest.models where entry.leaderboardId != current.leaderboardId {
            guard let scores = completeScores(entry, sets: manifest.datasets),
                  let (gain, wins) = accuracyWin(scores, over: currentScores, entry: entry, current: current,
                                                 manifest: manifest, policy: policy) else { continue }
            guard let model = entry.runtime else {
                if !entry.isCloudOnly { waiting.append(entry.leaderboardId) }
                continue
            }
            guard model.languages.contains(policy.language),
                  policy.allowedLicenses.contains(model.license),
                  versionAtLeast(policy.engineVersion, model.minEngine) else { continue }
            better.append(RadarCandidate(model: model, averageWER: entry.averageWER, gain: gain,
                                         setWins: wins, setCount: manifest.datasets.count))
        }
        // Models over the limit are the largest, so they never push a smaller one off the front.
        let front = paretoFront(better)
        return RadarResult(upgrades: front.filter { $0.model.bytes <= policy.maxBytes },
                           overSizeLimit: front.filter { $0.model.bytes > policy.maxBytes },
                           waitingOnRuntime: waiting.sorted())
    }

    /// Does the manifest have the scores of the active model? Without them nothing
    /// can be compared, which is not the same as "no better model".
    public static func canCompare(manifest: RadarManifest, activeRuntimeID: String) -> Bool {
        manifest.entry(runtimeID: activeRuntimeID).map { completeScores($0, sets: manifest.datasets) != nil } ?? false
    }

    private static func completeScores(_ entry: RadarManifest.Entry, sets: [String]) -> [String: Double]? {
        var out: [String: Double] = [:]
        for set in sets {
            guard let value = entry.scores[set] ?? nil else { return nil }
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

    /// Keep candidates that no other candidate beats on both WER and download size.
    static func paretoFront(_ candidates: [RadarCandidate]) -> [RadarCandidate] {
        candidates.filter { c in
            !candidates.contains { o in
                o.model.id != c.model.id
                    && o.averageWER <= c.averageWER && o.model.bytes <= c.model.bytes
                    && (o.averageWER < c.averageWER || o.model.bytes < c.model.bytes)
            }
        }
        .sorted { ($0.averageWER, $0.model.bytes) < ($1.averageWER, $1.model.bytes) }
    }

    /// Semantic version compare on dot-separated integers: is `installed` >= `required`?
    /// A version that doesn't parse (e.g. "0.6.1-rc1") never counts as satisfied.
    static func versionAtLeast(_ installed: String, _ required: String) -> Bool {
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
