import Foundation

/// CGEventFlags bits, as raw values, so this file needs no CoreGraphics.
public enum ModifierFlags {
    public static let control: UInt64 = 0x0004_0000      // .maskControl
    public static let shift: UInt64 = 0x0002_0000        // .maskShift
    public static let option: UInt64 = 0x0008_0000       // .maskAlternate
    public static let command: UInt64 = 0x0010_0000      // .maskCommand
    public static let secondaryFn: UInt64 = 0x0080_0000  // .maskSecondaryFn
    // Device-dependent bits for the right-hand keys (IOLLEvent.h).
    public static let rightCommandDevice: UInt64 = 0x0000_0010 // NX_DEVICERCMDKEYMASK
    public static let rightOptionDevice: UInt64 = 0x0000_0040  // NX_DEVICERALTKEYMASK
    public static let rightControlDevice: UInt64 = 0x0000_2000 // NX_DEVICERCTLKEYMASK
    public static let leftControlDevice: UInt64 = 0x0000_0001  // NX_DEVICELCTLKEYMASK
    public static let leftCommandDevice: UInt64 = 0x0000_0008  // NX_DEVICELCMDKEYMASK
    public static let leftOptionDevice: UInt64 = 0x0000_0020   // NX_DEVICELALTKEYMASK
}

extension HotkeyChoice {
    /// The flag that is set whenever this key (or its left-hand twin) is down.
    var genericFlag: UInt64 {
        switch self {
        case .rightOption: ModifierFlags.option
        case .rightCommand: ModifierFlags.command
        case .rightControl: ModifierFlags.control
        case .fn: ModifierFlags.secondaryFn
        }
    }

    /// The flag set only for this exact key, when the keyboard reports one.
    var deviceFlag: UInt64? {
        switch self {
        case .rightOption: ModifierFlags.rightOptionDevice
        case .rightCommand: ModifierFlags.rightCommandDevice
        case .rightControl: ModifierFlags.rightControlDevice
        case .fn: nil
        }
    }

    /// The flag set only for the left-hand twin of this key.
    var twinDeviceFlag: UInt64? {
        switch self {
        case .rightOption: ModifierFlags.leftOptionDevice
        case .rightCommand: ModifierFlags.leftCommandDevice
        case .rightControl: ModifierFlags.leftControlDevice
        case .fn: nil
        }
    }
}

/// Turns raw key events into dictation actions for the chosen hotkey and mode.
///
/// Hold mode: press starts, release stops. Toggle mode: one press starts, the
/// next press stops. In both modes Escape cancels while dictating, and typing
/// another key while the press that started dictation is still held cancels
/// it, because that is a chord like Option+E, not dictation.
public struct HotkeyTracker: Sendable {
    public enum Action: Equatable, Sendable {
        case none
        case press
        case release(heldFor: TimeInterval)
        case cancel
    }

    public static let escapeKeyCode: Int64 = 53
    /// Toggle mode reports at least this much "held" time on the stop press, so
    /// a quick start-stop still counts as a real recording.
    public static let toggleMinimumHeld: TimeInterval = DictationStateMachine.minimumHold * 2

    public private(set) var choice: HotkeyChoice
    public private(set) var mode: HotkeyMode
    /// Whether the hotkey is physically down right now.
    public private(set) var isKeyDown = false
    /// True while the current physical press is the one that started dictation.
    private var pressStartedDictation = false
    private var startedAt: Date?

    public init(choice: HotkeyChoice = .rightOption, mode: HotkeyMode = .hold) {
        self.choice = choice
        self.mode = mode
    }

    /// After a change of key or mode, the key's state is unknown. Ignore it
    /// until an event shows its modifier fully released.
    private var awaitingRelease = false

    /// Switch key or mode. Forgets any press in progress. `currentFlags` is
    /// the modifier state right now: if the new key's modifier is held, wait
    /// for it to be released before reacting.
    public mutating func configure(choice: HotkeyChoice, mode: HotkeyMode, currentFlags: UInt64 = 0) {
        self.choice = choice
        self.mode = mode
        reset()
        awaitingRelease = currentFlags & choice.genericFlag != 0
    }

    public mutating func reset() {
        isKeyDown = false
        pressStartedDictation = false
        startedAt = nil
    }

    /// Is the hotkey down after this flagsChanged event for its own key code?
    ///
    /// The generic flag clear means up. Our device flag set means down. When
    /// only the left-hand twin's device flag is set, the keyboard does report
    /// device flags and our key is up. Only when no device flag is set at all
    /// (a keyboard that doesn't report them) does each event flip our key.
    public static func isDown(_ choice: HotkeyChoice, flags: UInt64, wasDown: Bool) -> Bool {
        guard flags & choice.genericFlag != 0 else { return false }
        guard let device = choice.deviceFlag else { return true }
        if flags & device != 0 { return true }
        if let twin = choice.twinDeviceFlag, flags & twin != 0 { return false }
        return !wasDown
    }

    /// Handle a flagsChanged event. `isRecording` is the dictation state right
    /// now, so toggle mode stops a recording that is actually running.
    /// `isDictating` is true while recording, transcribing or inserting: a
    /// press then can't start dictation, so it must not arm chord cancelling.
    public mutating func flagsChanged(keyCode: Int64, flags: UInt64, isRecording: Bool,
                                      isDictating: Bool = false, now: Date) -> Action {
        if awaitingRelease {
            // Any modifier event counts: the left twin's release has its own key code.
            if flags & choice.genericFlag == 0 { awaitingRelease = false }
            return .none
        }
        guard keyCode == choice.keyCode else { return .none }
        let down = Self.isDown(choice, flags: flags, wasDown: isKeyDown)
        guard down != isKeyDown else { return .none }
        isKeyDown = down
        return down ? keyPressed(isRecording: isRecording, isDictating: isDictating, now: now) : keyReleased(now: now)
    }

    private mutating func keyPressed(isRecording: Bool, isDictating: Bool, now: Date) -> Action {
        if mode == .toggle, isRecording {
            let held = max(now.timeIntervalSince(startedAt ?? now), Self.toggleMinimumHeld)
            pressStartedDictation = false
            startedAt = nil
            return .release(heldFor: held)
        }
        // Busy transcribing or inserting: this press does nothing, so a chord
        // like Command-C typed now must not cancel the transcription.
        guard !isDictating else { return .none }
        pressStartedDictation = true
        startedAt = now
        return .press
    }

    private mutating func keyReleased(now: Date) -> Action {
        guard pressStartedDictation else { return .none }
        pressStartedDictation = false
        guard mode == .hold else { return .none } // toggle keeps recording until the next press
        let held = now.timeIntervalSince(startedAt ?? now)
        startedAt = nil
        return .release(heldFor: held)
    }

    /// Handle a keyDown event. Returns the action and whether to swallow the event.
    public mutating func keyDown(keyCode: Int64, isDictating: Bool) -> (action: Action, swallow: Bool) {
        if keyCode == Self.escapeKeyCode, isDictating {
            pressStartedDictation = false
            startedAt = nil
            return (.cancel, true)
        }
        if pressStartedDictation {
            pressStartedDictation = false
            startedAt = nil
            return (.cancel, false)
        }
        return (.none, false)
    }
}
