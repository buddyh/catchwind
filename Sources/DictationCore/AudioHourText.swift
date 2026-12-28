import Foundation

/// Says a leaderboard speed as a time people can picture. "8717× real time"
/// means that one hour of audio takes 0.4 seconds.
public enum AudioHourText {
    /// How long one hour of audio takes, e.g. "0.4 s", "43 s" or "6 min".
    /// Nil when the speed is missing or broken.
    public static func time(rtfx: Double) -> String? {
        guard rtfx.isFinite, rtfx > 0 else { return nil }
        let seconds = 3600 / rtfx
        guard seconds.isFinite, seconds < 360_000 else { return nil }
        if seconds < 0.1 { return "under 0.1 s" }
        if seconds < 9.95 { return String(format: "%.1f s", seconds) }
        if seconds < 119.5 { return "\(Int(seconds.rounded())) s" }
        return "\(Int((seconds / 60).rounded())) min"
    }
}
