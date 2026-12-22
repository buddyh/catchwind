import Foundation

/// Rules for app updates that can be tested without the updater itself.
public enum UpdatePolicy {
    /// Updates are on only in builds that carry the public signing key. The
    /// release script adds it, so source builds and forks never have it.
    public static func isEnabled(publicKey: String?) -> Bool {
        guard let publicKey else { return false }
        return !publicKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

/// Holds back a relaunch while the user dictates, and runs it when dictation ends.
@MainActor
public final class RelaunchGate {
    public private(set) var isDictating = false
    private var held: [() -> Void] = []

    public init() {}

    /// Returns true if `action` has to wait. It then runs once, when dictation
    /// ends. When this returns false the caller goes ahead, and `action` never runs.
    public func hold(_ action: @escaping () -> Void) -> Bool {
        guard isDictating else { return false }
        held.append(action)
        return true
    }

    public func dictationChanged(isDictating: Bool) {
        self.isDictating = isDictating
        guard !isDictating else { return }
        let ready = held
        held.removeAll()
        ready.forEach { $0() }
    }
}
