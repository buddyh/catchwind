import Foundation

/// Open ASR's publication date, Catchwind's source verification and a Mac's
/// last sync are different events. Only a successful daily import verifies scores.
public struct RadarDataAge: Equatable, Sendable {
    public static let maxAge: TimeInterval = 36 * 3600
    static let clockTolerance: TimeInterval = 5 * 60
    public let verifiedAt: Date?
    public let needsWarning: Bool

    public init(manifest: RadarManifest, now: Date) {
        self.init(checkedAt: manifest.checkedAt, generatedAt: manifest.generatedAt, now: now)
    }

    public init(checkedAt: String?, generatedAt: String, now: Date) {
        guard let checked = checkedAt.flatMap(RadarManifest.date(from:)),
              let generated = RadarManifest.date(from: generatedAt),
              checked >= generated, checked <= now + Self.clockTolerance else {
            self.init(verifiedAt: nil, now: now)
            return
        }
        self.init(verifiedAt: checked, now: now)
    }

    public init(verifiedAt: Date?, now: Date) {
        self.verifiedAt = verifiedAt
        needsWarning = verifiedAt.map { now.timeIntervalSince($0) > Self.maxAge || $0 > now + Self.clockTolerance } ?? true
    }

    public func menuStatus(checked: Bool, refreshOK: Bool) -> String {
        guard checked else { return "Waiting to sync" }
        guard refreshOK else { return "Sync failed · Saved scores" }
        guard verifiedAt != nil else { return "Source check unavailable" }
        return needsWarning ? "Source check overdue" : "Up to date"
    }
}

public enum RadarCheckSchedule {
    public static let normal: TimeInterval = 6 * 3600
    public static let retry: TimeInterval = 15 * 60

    /// Base the next deadline on completion, including after a manual check.
    public static func due(after attempt: Date?, success: Bool, now: Date) -> Bool {
        guard let attempt, attempt <= now else { return true }
        return now.timeIntervalSince(attempt) >= (success ? normal : retry)
    }
}
