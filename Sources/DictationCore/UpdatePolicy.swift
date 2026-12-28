import Foundation

/// Rules for app updates that can be tested without the updater itself.
public enum UpdatePolicy {
    /// Source builds omit the verification key, so the updater stays inactive.
    public static func isEnabled(publicKey: String?) -> Bool {
        guard let publicKey else { return false }
        return !publicKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

/// Keep the app alive through dictation, an open file transcript or a model test.
@MainActor
public final class RelaunchGate {
    public private(set) var isDictating = false
    private var fileOpen = false
    private var comparing = false
    private var occupied: Bool { isDictating || fileOpen || comparing }
    private var held: [() -> Void] = []

    public init() {}

    /// If true, the action runs once when idle. Otherwise the caller can proceed now.
    public func hold(_ action: @escaping () -> Void) -> Bool {
        guard occupied else { return false }
        held.append(action)
        return true
    }

    public func dictationChanged(isDictating: Bool) {
        self.isDictating = isDictating
        resumeIfIdle()
    }

    public func fileChanged(isOpen: Bool) {
        fileOpen = isOpen
        resumeIfIdle()
    }

    public func comparisonChanged(isRunning: Bool) {
        comparing = isRunning
        resumeIfIdle()
    }

    private func resumeIfIdle() {
        guard !occupied else { return }
        let ready = held
        held.removeAll()
        ready.forEach { $0() }
    }
}
