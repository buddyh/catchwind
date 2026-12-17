import Foundation

/// Decides when an upgrade is worth interrupting the user for.
///
/// - A candidate must keep qualifying for `hold` (48 h) before it alerts, so a
///   one-day leaderboard blip never reaches the user. If it stops qualifying,
///   the clock starts over.
/// - At most one alert per `cooldown` (14 days).
/// - Snooze and dismiss apply to one candidate *revision*: a new pinned
///   artifact for the same model can alert again, a refreshed manifest can't.
public struct AlertPacer: Sendable {
    public struct State: Codable, Equatable, Sendable {
        public var firstSeen: [String: Date] = [:]
        public var snoozedUntil: [String: Date] = [:]
        public var dismissed: Set<String> = []
        public var lastAlertAt: Date?
        public init() {}
    }

    public static let hold: TimeInterval = 48 * 3600
    public static let cooldown: TimeInterval = 14 * 24 * 3600

    public var state: State

    public init(state: State = .init()) { self.state = state }

    public static func key(_ candidate: RadarCandidate) -> String {
        "\(candidate.model.id)@\(candidate.model.revision)"
    }

    /// Record which candidates qualify now, and return the one to show, if any.
    /// `demo` skips the hold and the cooldown so the alert can be shown on day one.
    public mutating func candidateToShow(from upgrades: [RadarCandidate], now: Date, demo: Bool = false) -> RadarCandidate? {
        let current = Set(upgrades.map(Self.key))
        state.firstSeen = state.firstSeen.filter { current.contains($0.key) }
        for key in current where state.firstSeen[key] == nil { state.firstSeen[key] = now }
        state.snoozedUntil = state.snoozedUntil.filter { $0.value > now }

        if !demo, let last = state.lastAlertAt, now.timeIntervalSince(last) < Self.cooldown { return nil }
        return upgrades.first { candidate in
            let key = Self.key(candidate)
            guard !state.dismissed.contains(key), state.snoozedUntil[key] == nil else { return false }
            return demo || now.timeIntervalSince(state.firstSeen[key] ?? now) >= Self.hold
        }
    }

    public mutating func markShown(_ candidate: RadarCandidate, now: Date) {
        state.lastAlertAt = now
    }

    public mutating func snooze(_ candidate: RadarCandidate, until: Date) {
        state.snoozedUntil[Self.key(candidate)] = until
    }

    public mutating func dismiss(_ candidate: RadarCandidate) {
        state.dismissed.insert(Self.key(candidate))
    }
}
