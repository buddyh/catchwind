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
        /// The candidate currently on screen. It stays up across relaunches
        /// while it still qualifies, even inside the cooldown.
        public var shownKey: String?
        /// Snoozes that ran out. These come back even inside the cooldown,
        /// because the user asked to be reminded.
        public var reminders: Set<String> = []
        public init() {}

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            firstSeen = try c.decodeIfPresent([String: Date].self, forKey: .firstSeen) ?? [:]
            snoozedUntil = try c.decodeIfPresent([String: Date].self, forKey: .snoozedUntil) ?? [:]
            dismissed = try c.decodeIfPresent(Set<String>.self, forKey: .dismissed) ?? []
            lastAlertAt = try c.decodeIfPresent(Date.self, forKey: .lastAlertAt)
            shownKey = try c.decodeIfPresent(String.self, forKey: .shownKey)
            reminders = try c.decodeIfPresent(Set<String>.self, forKey: .reminders) ?? []
        }
    }

    public static let hold: TimeInterval = 48 * 3600
    public static let cooldown: TimeInterval = 14 * 24 * 3600

    public var state: State

    public init(state: State = .init()) { self.state = state }

    public static func key(_ candidate: RadarCandidate) -> String {
        "\(candidate.model.id)@\(candidate.model.revision)"
    }

    /// The model ID part of a key, "<model id>@<revision>".
    public static func modelID(fromKey key: String) -> String {
        guard let at = key.lastIndex(of: "@") else { return key }
        return String(key[..<at])
    }

    /// Keys the user said not to suggest again, sorted for display.
    public var dismissedKeys: [String] { state.dismissed.sorted() }

    /// Record which candidates qualify now, and return the one to show, if any.
    /// `demo` skips the hold and the cooldown so the alert can be shown on day one.
    /// `heldBack` still qualify but can't be shown now, because of the user's size
    /// limit. They keep their hold, snooze and place on screen, so changing the
    /// limit and changing it back loses nothing.
    public mutating func candidateToShow(from upgrades: [RadarCandidate], heldBack: [RadarCandidate] = [],
                                         now: Date, demo: Bool = false) -> RadarCandidate? {
        let held = Set(heldBack.map(Self.key))
        let current = held.union(upgrades.map(Self.key))
        state.firstSeen = state.firstSeen.filter { current.contains($0.key) }
        for key in current where state.firstSeen[key] == nil { state.firstSeen[key] = now }
        // A candidate that stops qualifying loses its snooze, so it must pass the hold again.
        state.snoozedUntil = state.snoozedUntil.filter { current.contains($0.key) }
        for (key, until) in state.snoozedUntil where until <= now { state.reminders.insert(key) }
        state.snoozedUntil = state.snoozedUntil.filter { $0.value > now }
        state.reminders = state.reminders.intersection(current).subtracting(state.dismissed)

        let available = upgrades.filter { c in
            let key = Self.key(c)
            return !state.dismissed.contains(key) && state.snoozedUntil[key] == nil
        }
        // 1. Keep the alert that is already up, while it still qualifies.
        if let shown = state.shownKey, let c = available.first(where: { Self.key($0) == shown }) { return c }
        if let shown = state.shownKey, !held.contains(shown) { state.shownKey = nil }
        // 2. A snooze that ran out.
        if let c = available.first(where: { state.reminders.contains(Self.key($0)) }) { return c }
        // 3. Something new, after the hold and outside the cooldown.
        if !demo, let last = state.lastAlertAt, now.timeIntervalSince(last) < Self.cooldown { return nil }
        return available.first { candidate in
            demo || now.timeIntervalSince(state.firstSeen[Self.key(candidate)] ?? now) >= Self.hold
        }
    }

    /// Call when the alert is put on screen.
    public mutating func markShown(_ candidate: RadarCandidate, now: Date) {
        let key = Self.key(candidate)
        // A reminder the user asked for doesn't restart the cooldown for other alerts.
        if state.shownKey != key, !state.reminders.contains(key) { state.lastAlertAt = now }
        // This one takes the place of an alert held back by the size limit, which returns later.
        if let old = state.shownKey, old != key { state.reminders.insert(old) }
        state.shownKey = key
        state.reminders.remove(key)
    }

    public mutating func snooze(_ candidate: RadarCandidate, until: Date) {
        let key = Self.key(candidate)
        state.snoozedUntil[key] = until
        if state.shownKey == key { state.shownKey = nil }
    }

    /// Undo a dismiss. The candidate may alert again on the next evaluation,
    /// under the usual hold and cooldown.
    public mutating func restore(key: String) {
        state.dismissed.remove(key)
    }

    public mutating func dismiss(_ candidate: RadarCandidate) {
        let key = Self.key(candidate)
        state.dismissed.insert(key)
        state.reminders.remove(key)
        if state.shownKey == key { state.shownKey = nil }
    }
}
