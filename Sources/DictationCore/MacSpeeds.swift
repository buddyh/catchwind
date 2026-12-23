import Foundation

/// How long each catalog model takes on real Macs, from data/runtime-catalog.json.
/// Leaderboard speed comes from a datacenter GPU and says little about a Mac.
public struct MacSpeeds: Codable, Equatable, Sendable {
    /// Machine name -> catalog model ID -> milliseconds for the same clip.
    public var machines: [String: [String: Double]]

    public init(machines: [String: [String: Double]] = [:]) { self.machines = machines }

    /// The times of two models on one machine that ran both. Times from
    /// different machines can't be compared, so nil when no machine did.
    public func times(_ a: String, _ b: String) -> (a: Double, b: Double)? {
        for name in machines.keys.sorted() {
            if let x = machines[name]?[a], let y = machines[name]?[b], x > 0, y > 0, x.isFinite, y.isFinite {
                return (x, y)
            }
        }
        return nil
    }
}
