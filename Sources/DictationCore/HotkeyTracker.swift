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
/// Hold mode: press starts and release stops. A press shorter than
/// `tapLimit` is a tap. Recording goes on for `doubleTapWindow` after a tap,
/// so nothing said is lost if a second tap follows. A second tap keeps
/// recording hands-free (`latch`) until the next press. Otherwise the tap is
/// reported as a short release, which the state machine discards.
///
/// Toggle mode: one press starts, the next press stops.
///
/// In both modes Escape cancels while dictating, and typing another key while
/// the press that started dictation is still held cancels it, because that is
/// a chord like Option+E, not dictation.
///
/// All times come from the caller, so the rules can be tested exactly. Call
/// `expireTap` before each event and when `tapDeadline` passes.
public struct HotkeyTracker: Sendable {
    public enum Action: Equatable, Sendable {
        case none
        case press
        case release(heldFor: TimeInterval)
        /// Recording goes on without the key held.
        case latch
        case cancel
    }

    public static let escapeKeyCode: Int64 = 53
    /// A press shorter than this is a tap, not a hold.
    public static let tapLimit: TimeInterval = DictationStateMachine.minimumHold
    /// The second tap must start less than this long after the first one ends.
    public static let doubleTapWindow: TimeInterval = 0.35
    /// Presses this soon after latching are ignored, so a stray third tap
    /// doesn't end hands-free dictation as it starts.
    public static let latchSettleTime: TimeInterval = 0.3
    /// Stop presses report at least this much "held" time, so a quick
    /// start-stop still counts as a real recording.
    public static let toggleMinimumHeld: TimeInterval = DictationStateMachine.minimumHold * 2

    private enum Phase: Equatable {
        case idle
        /// The hotkey is down and dictation runs. `isSecondTap` is true when
        /// this press followed a tap in time.
        case pressing(since: Date, startedAt: Date, isSecondTap: Bool)
        /// One tap ended. Recording waits for a second one.
        case tapped(heldFor: TimeInterval, startedAt: Date, deadline: Date)
        /// Toggle mode, after the start press was released.
        case toggled(startedAt: Date)
        /// Hands-free after a double tap.
        case latched(startedAt: Date, at: Date)
        /// A modifier-only hotkey went down while latched. It stops dictation
        /// when released, unless it turns out to be part of another shortcut.
        case stopping(startedAt: Date, latchedAt: Date)
    }

    public private(set) var hotkey: Hotkey
    public private(set) var mode: HotkeyMode
    /// Whether the hotkey is physically down right now.
    public private(set) var isKeyDown = false
    private var phase = Phase.idle
    /// Another modifier or the mouse was used during this press, so it isn't a clean tap.
    private var pressHadOtherInput = false
    /// After a change of key or mode, the key's state is unknown. Ignore it
    /// until an event shows its modifier fully released.
    private var awaitingRelease = false
    /// For a modifier-only combination: the modifiers held now are already
    /// part of another shortcut. Cleared when all modifiers are released.
    private var modifiersSpent = false
    /// The key of a custom shortcut whose key-down was swallowed. Its repeats
    /// and key-up are swallowed too, even after dictation ended.
    private var swallowedKey: Int64?

    public init(hotkey: Hotkey = .standard, mode: HotkeyMode = .hold) {
        self.hotkey = hotkey
        self.mode = mode
    }

    public init(choice: HotkeyChoice, mode: HotkeyMode) {
        self.init(hotkey: .preset(choice), mode: mode)
    }

    /// Switch key or mode. Forgets any press in progress. `currentFlags` is
    /// the modifier state right now: if the new key's modifier is held, wait
    /// for it to be released before reacting.
    public mutating func configure(hotkey: Hotkey, mode: HotkeyMode, currentFlags: UInt64 = 0) {
        self.hotkey = hotkey
        self.mode = mode
        reset(currentFlags: currentFlags)
    }

    public mutating func configure(choice: HotkeyChoice, mode: HotkeyMode, currentFlags: UInt64 = 0) {
        configure(hotkey: .preset(choice), mode: mode, currentFlags: currentFlags)
    }

    public mutating func reset(currentFlags: UInt64 = 0) {
        isKeyDown = false
        phase = .idle
        pressHadOtherInput = false
        awaitingRelease = false
        modifiersSpent = false
        switch hotkey {
        case let .preset(choice): awaitingRelease = currentFlags & choice.genericFlag != 0
        case .custom: modifiersSpent = !ShortcutModifiers(flags: currentFlags).isEmpty
        }
    }

    // MARK: State for the caller

    public var isHandsFree: Bool {
        switch phase {
        case .latched, .stopping: true
        default: false
        }
    }

    /// When to call `expireTap` if nothing else happens first.
    public var tapDeadline: Date? {
        if case let .tapped(_, _, deadline) = phase { return deadline }
        return nil
    }

    /// True while dictation depends on seeing the hotkey released. If that
    /// event is lost, call `releaseWasMissed`.
    public var needsRelease: Bool {
        guard isKeyDown else { return false }
        switch phase {
        case .pressing: return mode == .hold
        case .stopping: return true
        default: return false
        }
    }

    // MARK: Time and interruptions

    /// Ends the wait for a second tap once its time is up.
    public mutating func expireTap(now: Date) -> Action {
        guard case let .tapped(held, _, deadline) = phase, now >= deadline else { return .none }
        phase = .idle
        return .release(heldFor: held)
    }

    /// The key is up but its event never came, for example because macOS
    /// paused the event tap. The real release time is unknown, so this never
    /// counts as a tap.
    public mutating func releaseWasMissed(isRecording: Bool, now: Date) -> Action {
        guard isKeyDown else { return .none }
        isKeyDown = false
        if case .pressing = phase { pressHadOtherInput = true }
        return keyReleased(isRecording: isRecording, now: now)
    }

    /// The mouse was clicked while the hotkey is down, as in Option-click. The
    /// press isn't a clean tap then, and it doesn't stop hands-free dictation.
    public mutating func mouseClicked() {
        if isKeyDown { pressHadOtherInput = true }
    }

    /// End dictation now, without a key press: the Mac sleeps, permission is
    /// lost, or the hotkey changes. Reports how long dictation ran.
    public mutating func finish(now: Date, currentFlags: UInt64 = 0) -> Action {
        let action: Action
        switch phase {
        case .idle:
            action = .none
        case let .tapped(held, _, _):
            action = .release(heldFor: held)
        case let .pressing(since, _, _) where mode == .hold:
            action = .release(heldFor: now.timeIntervalSince(since))
        case let .pressing(_, startedAt, _):
            action = .release(heldFor: now.timeIntervalSince(startedAt))
        case let .toggled(startedAt), let .latched(startedAt, _), let .stopping(startedAt, _):
            action = .release(heldFor: max(now.timeIntervalSince(startedAt), Self.toggleMinimumHeld))
        }
        reset(currentFlags: currentFlags)
        return action
    }

    // MARK: Key events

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
    /// now, so a press stops a recording that is actually running.
    /// `isDictating` is true while recording, transcribing or inserting: a
    /// press then can't start dictation, so it must not arm chord cancelling.
    public mutating func flagsChanged(keyCode: Int64, flags: UInt64, isRecording: Bool,
                                      isDictating: Bool = false, now: Date) -> Action {
        let held = ShortcutModifiers(flags: flags)
        if awaitingRelease, case let .preset(choice) = hotkey {
            // Any modifier event counts: the left twin's release has its own key code.
            if flags & choice.genericFlag == 0 { awaitingRelease = false }
            return .none
        }
        if held.isEmpty { modifiersSpent = false }

        // Another modifier joined in, so this isn't a clean tap of the hotkey.
        let hasOthers = !held.subtracting(ownModifiers).isEmpty
        if hasOthers {
            pressHadOtherInput = true
            // Letting go of the extra modifier first must not look like a press.
            if !isKeyDown { modifiersSpent = true }
            if case let .tapped(heldFor, _, _) = phase {
                phase = .idle
                return .release(heldFor: heldFor)
            }
        }

        let down: Bool
        switch hotkey {
        case let .preset(choice):
            guard keyCode == choice.keyCode else { return .none }
            down = Self.isDown(choice, flags: flags, wasDown: isKeyDown)
        case let .custom(shortcut):
            let complete = shortcut.modifiers.isSubset(of: held)
            if shortcut.keyCode != nil {
                // The key itself arrives as keyDown. Letting go of a modifier ends the press.
                down = isKeyDown && complete
            } else {
                down = isKeyDown ? complete : complete && !hasOthers && !modifiersSpent
            }
        }
        guard down != isKeyDown else { return .none }
        isKeyDown = down
        guard down else { return keyReleased(isRecording: isRecording, now: now) }
        pressHadOtherInput = hasOthers
        return keyPressed(isRecording: isRecording, isDictating: isDictating, now: now)
    }

    /// Handle a keyDown event. Returns the action and whether to swallow the event.
    public mutating func keyDown(keyCode: Int64, flags: UInt64 = 0, isRepeat: Bool = false, isRecording: Bool = false,
                                 isDictating: Bool, now: Date = .distantPast) -> (action: Action, swallow: Bool) {
        // Part of pressing Fn, not typing.
        guard keyCode != ShortcutKeys.globe else { return (.none, false) }
        // A new press of a swallowed key means that its key-up was missed.
        if !isRepeat, swallowedKey == keyCode { swallowedKey = nil }
        let held = ShortcutModifiers(flags: flags, keyCode: keyCode)
        if case let .custom(shortcut) = hotkey, shortcut.keyCode == keyCode {
            if isRepeat, swallowedKey == keyCode || held == shortcut.modifiers { return (.none, true) }
            if !isRepeat {
                // Still down from the press before: end that one first.
                let missed = releaseWasMissed(isRecording: isRecording, now: now)
                if missed != .none { return (missed, held == shortcut.modifiers) }
                if held == shortcut.modifiers {
                    swallowedKey = keyCode
                    isKeyDown = true
                    pressHadOtherInput = false
                    return (keyPressed(isRecording: isRecording, isDictating: isDictating, now: now), true)
                }
            }
        }
        if !held.isEmpty { modifiersSpent = true }

        if keyCode == Self.escapeKeyCode, isDictating {
            phase = .idle
            return (.cancel, true)
        }
        switch phase {
        case .pressing, .tapped:
            phase = .idle
            return (.cancel, false)
        case .stopping:
            pressHadOtherInput = true // Command-C and the like: keep dictating
            return (.none, false)
        case .idle, .toggled, .latched:
            return (.none, false)
        }
    }

    /// Handle a keyUp event. Only a custom shortcut with a key uses these.
    public mutating func keyUp(keyCode: Int64, isRecording: Bool, now: Date) -> (action: Action, swallow: Bool) {
        guard keyCode == swallowedKey else { return (.none, false) }
        swallowedKey = nil
        guard isKeyDown else { return (.none, true) }
        isKeyDown = false
        return (keyReleased(isRecording: isRecording, now: now), true)
    }

    // MARK: Presses

    /// The modifiers that belong to the hotkey itself.
    private var ownModifiers: ShortcutModifiers {
        switch hotkey {
        case let .preset(choice): ShortcutModifiers(flags: choice.genericFlag)
        case let .custom(shortcut):
            // Many keyboards need Fn to type F5, so Fn may come and go with it.
            if let keyCode = shortcut.keyCode, ShortcutKeys.setsFnFlag(keyCode) {
                shortcut.modifiers.union(.fn)
            } else {
                shortcut.modifiers
            }
        }
    }

    private mutating func keyPressed(isRecording: Bool, isDictating: Bool, now: Date) -> Action {
        if isRecording {
            switch phase {
            case let .tapped(_, startedAt, _):
                phase = .pressing(since: now, startedAt: startedAt, isSecondTap: true)
                return .none
            case .pressing, .stopping:
                return .none // a repeated press without a release between
            case let .latched(startedAt, latchedAt):
                guard now.timeIntervalSince(latchedAt) >= Self.latchSettleTime else { return .none }
                if hotkey.isModifierOnly {
                    phase = .stopping(startedAt: startedAt, latchedAt: latchedAt)
                    return .none
                }
                return stop(startedAt: startedAt, now: now)
            case let .toggled(startedAt):
                return stop(startedAt: startedAt, now: now)
            case .idle:
                return stop(startedAt: now, now: now)
            }
        }
        // Busy transcribing or inserting: this press does nothing, so a chord
        // like Command-C typed now must not cancel the transcription.
        guard !isDictating else {
            phase = .idle
            return .none
        }
        phase = .pressing(since: now, startedAt: now, isSecondTap: false)
        return .press
    }

    private mutating func stop(startedAt: Date, now: Date) -> Action {
        phase = .idle
        return .release(heldFor: max(now.timeIntervalSince(startedAt), Self.toggleMinimumHeld))
    }

    private mutating func keyReleased(isRecording: Bool, now: Date) -> Action {
        switch phase {
        case let .pressing(since, startedAt, isSecondTap):
            if mode == .toggle { // keeps recording until the next press
                phase = .toggled(startedAt: startedAt)
                return .none
            }
            let held = now.timeIntervalSince(since)
            guard held < Self.tapLimit, isRecording, !pressHadOtherInput else {
                phase = .idle
                return .release(heldFor: held)
            }
            if isSecondTap {
                phase = .latched(startedAt: startedAt, at: now)
                return .latch
            }
            phase = .tapped(heldFor: held, startedAt: startedAt, deadline: now + Self.doubleTapWindow)
            return .none
        case let .stopping(startedAt, latchedAt):
            if pressHadOtherInput {
                phase = .latched(startedAt: startedAt, at: latchedAt)
                return .none
            }
            return stop(startedAt: startedAt, now: now)
        case .idle, .tapped, .toggled, .latched:
            return .none
        }
    }
}
