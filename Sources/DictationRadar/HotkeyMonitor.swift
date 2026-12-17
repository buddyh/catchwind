import AppKit
import CoreGraphics
import DictationCore

/// Dictation hotkey (any `HotkeyChoice`, hold or toggle), with Escape to cancel.
///
/// Uses a session event tap, which needs the Accessibility permission. The
/// key and mode decisions live in `HotkeyTracker`; this class only feeds it
/// events. `configure` changes the key or mode without restarting the tap.
@MainActor
final class HotkeyMonitor {
    var onPress: (() -> Void)?
    var onRelease: ((TimeInterval) -> Void)?
    var onCancel: (() -> Void)?
    /// Set by the controller so Escape is swallowed only while dictation is active.
    var isDictating: () -> Bool = { false }
    /// Set by the controller so toggle mode knows whether a press should stop.
    var isRecording: () -> Bool = { false }

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var tracker = HotkeyTracker()

    var choice: HotkeyChoice { tracker.choice }
    var mode: HotkeyMode { tracker.mode }

    /// Use a different key or mode from the next event on.
    func configure(choice: HotkeyChoice, mode: HotkeyMode) {
        guard choice != tracker.choice || mode != tracker.mode else { return }
        tracker.configure(choice: choice, mode: mode,
                          currentFlags: CGEventSource.flagsState(.combinedSessionState).rawValue)
    }

    /// Returns false if the tap could not be created (no Accessibility permission).
    @discardableResult
    func start() -> Bool {
        guard tap == nil else { return true }
        let mask = (1 << CGEventType.flagsChanged.rawValue) | (1 << CGEventType.keyDown.rawValue)
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: CGEventMask(mask),
            callback: { _, type, event, refcon in
                guard let refcon else { return Unmanaged.passUnretained(event) }
                let monitor = Unmanaged<HotkeyMonitor>.fromOpaque(refcon).takeUnretainedValue()
                let swallow = MainActor.assumeIsolated { monitor.handle(type: type, event: event) }
                return swallow ? nil : Unmanaged.passUnretained(event)
            },
            userInfo: refcon
        ) else { return false }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        self.tap = tap
        self.source = source
        return true
    }

    /// Returns true when the event should be swallowed.
    private func handle(type: CGEventType, event: CGEvent) -> Bool {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return false

        case .flagsChanged:
            let action = tracker.flagsChanged(
                keyCode: event.getIntegerValueField(.keyboardEventKeycode),
                flags: event.flags.rawValue,
                isRecording: isRecording(),
                isDictating: isDictating(),
                now: Date()
            )
            perform(action)
            return false

        case .keyDown:
            let result = tracker.keyDown(
                keyCode: event.getIntegerValueField(.keyboardEventKeycode),
                isDictating: isDictating()
            )
            perform(result.action)
            return result.swallow

        default:
            return false
        }
    }

    private func perform(_ action: HotkeyTracker.Action) {
        switch action {
        case .none: break
        case .press: onPress?()
        case let .release(held): onRelease?(held)
        case .cancel: onCancel?()
        }
    }
}
