import Foundation

/// What a suggestion says about itself, in the menu, the Radar page and the test result.
extension RadarCandidate {
    /// "More accurate", "Faster" or "Smaller", to put before "model".
    public var kindOfModel: String {
        switch reason {
        case .moreAccurate: "More accurate"
        case .faster: "Faster"
        case .smaller: "Smaller"
        }
    }

    /// Its accuracy on the leaderboard next to the current model's.
    public var accuracyText: String {
        if abs(gain) < 0.005 { return "The same average WER" }
        return String(format: "%.2f points %@ average WER", abs(gain), gain > 0 ? "lower" : "higher")
    }

    /// One or two sentences on why it is worth a try.
    public func comparison(with current: String) -> String {
        switch reason {
        case .moreAccurate:
            return "\(accuracyText) than \(current) (\(setWins) of \(setCount) test sets better)."
        case .faster:
            let speed = timesFaster.map { String(format: "%.1f times as fast as %@ on the same Mac.", $0, current) }
            return [speed, accuracyText + "."].compactMap { $0 }.joined(separator: " ")
        case .smaller:
            let saved = ByteCountFormatter.string(fromByteCount: bytesSaved, countStyle: .file)
            return "\(saved) smaller than \(current). \(accuracyText)."
        }
    }
}
