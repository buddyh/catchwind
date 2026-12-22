import Foundation

/// Turns the key events of a "press your shortcut" field into a hotkey.
///
/// A key with modifiers is taken when the key goes down. Modifiers alone are
/// taken when all of them are released, so ⌃⌥ can still become ⌃⌥D. A preset
/// key pressed alone selects that preset. Escape alone cancels.
public struct ShortcutRecorder: Sendable {
    public enum Outcome: Equatable, Sendable {
        /// Still waiting. `preview` is what is held right now.
        case waiting
        case rejected(CustomShortcut.Problem)
        case captured(Hotkey)
        case cancelled
    }

    /// The modifiers held right now, for a live preview.
    public private(set) var held: ShortcutModifiers = []
    /// Every modifier pressed since the last time none was held.
    private var peak: ShortcutModifiers = []
    private var peakKeyCodes: Set<Int64> = []
    /// A key was pressed with these modifiers, so releasing them means nothing.
    private var usedWithKey = false
    private let system: Set<CustomShortcut>

    /// `heldFlags` are the modifiers down when recording starts. They count
    /// only once they have been released.
    public init(system: Set<CustomShortcut> = [], heldFlags: UInt64 = 0) {
        self.system = system
        usedWithKey = !ShortcutModifiers(flags: heldFlags).isEmpty
    }

    public mutating func flagsChanged(keyCode: Int64, flags: UInt64) -> Outcome {
        if keyCode == ShortcutKeys.capsLock { return .rejected(.capsLock) }
        let now = ShortcutModifiers(flags: flags)
        // A bigger set means this key went down, a smaller one that it came up.
        if !now.subtracting(held).isEmpty { peakKeyCodes.insert(keyCode) }
        held = now
        peak.formUnion(now)
        guard now.isEmpty else { return .waiting }

        defer { peak = []; peakKeyCodes = []; usedWithKey = false }
        guard !peak.isEmpty, !usedWithKey else { return .waiting }
        if peakKeyCodes.count == 1, let preset = HotkeyChoice.allCases.first(where: { peakKeyCodes.contains($0.keyCode) }) {
            return .captured(.preset(preset))
        }
        return evaluate(CustomShortcut(keyCode: nil, modifiers: peak))
    }

    public mutating func keyDown(keyCode: Int64, flags: UInt64, isRepeat: Bool = false) -> Outcome {
        guard !isRepeat, keyCode != ShortcutKeys.globe else { return .waiting }
        let modifiers = ShortcutModifiers(flags: flags, keyCode: keyCode)
        if keyCode == HotkeyTracker.escapeKeyCode, modifiers.isEmpty { return .cancelled }
        usedWithKey = !held.isEmpty
        return evaluate(CustomShortcut(keyCode: keyCode, modifiers: modifiers))
    }

    private func evaluate(_ shortcut: CustomShortcut) -> Outcome {
        if let problem = shortcut.problem(system: system) { return .rejected(problem) }
        return .captured(.custom(shortcut))
    }
}
