import DictationCore
import Foundation

/// A successful HTTP request alone says nothing about how current Open ASR's scores are.
struct LeaderboardSyncStatus {
    let title: String
    let source: String
    let device: String
    let warning: Bool

    @MainActor init(model: AppModel, now: Date) {
        let verified = model.radarDataAge?.verifiedAt
        let attempt = model.radarLastChecked
        let age = RadarDataAge(verifiedAt: verified, now: now)
        let hasScores = model.leaderboardVersion != nil
        let failed = attempt != nil && !model.radarLastCheckOK
        warning = !model.radarChecking && (failed || !hasScores || age.needsWarning)
        if model.radarChecking {
            title = "Checking for new Open ASR results…"
        } else if !hasScores {
            title = "Open ASR results are unavailable."
        } else if failed {
            title = "Couldn’t sync. Showing saved Open ASR results."
        } else if attempt == nil {
            title = "Showing saved Open ASR results."
        } else if verified == nil {
            title = "Open ASR verification date unavailable."
        } else if age.needsWarning {
            title = "Catchwind’s daily Open ASR check is overdue."
        } else {
            title = "You have the latest Open ASR results."
        }

        let published = model.leaderboardUpdated.flatMap(Self.publicationDate)
        var details: [String] = []
        if let published { details.append("Open ASR updated scores \(Self.shortDate(published, now: now)).") }
        if let verified { details.append("Catchwind verified them \(Self.shortDate(verified, now: now)).") }
        if published == nil, let verified { details = ["Catchwind verified scores \(Self.shortDate(verified, now: now))."] }
        source = details.isEmpty ? "Catchwind checks the Open ASR Leaderboard daily." : details.joined(separator: " ")

        if model.radarChecking {
            device = "This Mac syncs at launch and every 6 hours."
        } else if failed {
            let when = model.radarLastSynced.map { "Last synced \(RelativeTimeText.format($0, relativeTo: now)). " } ?? ""
            device = when + "This Mac retries every 15 minutes."
        } else if let attempt {
            device = "Checked on this Mac \(RelativeTimeText.format(attempt, relativeTo: now)) · Syncs every 6 hours"
        } else {
            device = "This Mac syncs at launch and every 6 hours."
        }
    }

    private static func publicationDate(_ value: String) -> Date? {
        let parser = DateFormatter()
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.dateFormat = "d MMMM yyyy"
        return parser.date(from: value)
    }

    private static func shortDate(_ date: Date, now: Date) -> String {
        if Calendar.current.isDate(date, equalTo: now, toGranularity: .year) {
            return date.formatted(.dateTime.month(.abbreviated).day())
        }
        return date.formatted(date: .abbreviated, time: .omitted)
    }
}
