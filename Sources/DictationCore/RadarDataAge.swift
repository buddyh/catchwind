import Foundation

/// How long ago the daily job last checked the leaderboard. This is not when
/// this app last fetched the file: a fetch can succeed while the job is broken
/// and the file is weeks old.
public enum RadarDataAge: Equatable, Sendable {
    case current(days: Int)
    case old(days: Int)
    /// No usable date in the manifest.
    case unknown

    /// Data older than this gets a warning.
    public static let maxAge: TimeInterval = 14 * day
    /// A date this far in the future is a clock difference, not a bad date.
    static let clockTolerance: TimeInterval = day
    private static let day: TimeInterval = 24 * 3600

    public init(manifest: RadarManifest, now: Date) {
        self.init(checkedAt: manifest.checkedAt, generatedAt: manifest.generatedAt, now: now)
    }

    /// Uses `checkedAt`, or `generatedAt` when that is missing or not usable.
    public init(checkedAt: String?, generatedAt: String, now: Date) {
        let ages = [checkedAt, generatedAt]
            .compactMap { $0.flatMap(RadarManifest.date(from:)) }
            .map { now.timeIntervalSince($0) }
        guard let age = ages.first(where: { $0 >= -Self.clockTolerance }) else {
            self = .unknown
            return
        }
        let days = max(0, Int(age / Self.day))
        self = age > Self.maxAge ? .old(days: days) : .current(days: days)
    }

    public var needsWarning: Bool {
        if case .current = self { return false }
        return true
    }

    /// e.g. "Leaderboard data is 3 days old."
    public var summary: String {
        switch self {
        case .current(days: 0): "Leaderboard data is less than a day old."
        case .current(days: 1): "Leaderboard data is 1 day old."
        case .current(let days): "Leaderboard data is \(days) days old."
        case .old(let days): "Leaderboard data is \(days) days old. Newer models may be missing."
        case .unknown: "The age of the leaderboard data is unknown. Newer models may be missing."
        }
    }

    /// The end of the radar line in the menu. It never says "up to date" when
    /// the data is old, even if the last fetch worked.
    public func menuStatus(checked: Bool, refreshOK: Bool) -> String {
        guard checked else { return "not checked yet" }
        let warning: String? = switch self {
        case .current: nil
        case .old(let days): "data is \(days) days old"
        case .unknown: "data age unknown"
        }
        if refreshOK { return warning ?? "up to date" }
        return "update check failed, " + (warning ?? "using saved data")
    }
}
