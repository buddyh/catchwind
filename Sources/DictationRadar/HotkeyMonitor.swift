import AppKit
import CoreGraphics

/// Push-to-talk on Right Option, with Escape to cancel.
///
/// Uses a session event tap, which needs the Accessibility permission. If
/// another key is pressed while Right Option is held, the hold is treated as a
/// normal Option chord (for typing special characters) and the recording is
/// cancelled.
@MainActor
final class HotkeyMonitor {
    static let rightOptionKeyCode: Int64 = 61
    static let escapeKeyCode: Int64 = 53

    var onPress: (() -> Void)?
    var onRelease: ((TimeInterval) -> Void)?
    var onCancel: (() -> Void)?
    /// Set by the controller so Escape is swallowed only while dictation is active.
    var isDictating: () -> Bool = { false }

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var holding = false
    private var pressedAt: Date?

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
            let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
            guard keyCode == Self.rightOptionKeyCode else { return false }
            let down = event.flags.contains(.maskAlternate)
            if down && !holding {
                holding = true
                pressedAt = Date()
                onPress?()
            } else if !down && holding {
                holding = false
                let held = Date().timeIntervalSince(pressedAt ?? Date())
                pressedAt = nil
                onRelease?(held)
            }
            return false

        case .keyDown:
            let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
            if keyCode == Self.escapeKeyCode, isDictating() {
                holding = false
                pressedAt = nil
                onCancel?()
                return true
            }
            if holding {
                // An Option chord like Option+E: the user is typing, not dictating.
                holding = false
                pressedAt = nil
                onCancel?()
            }
            return false

        default:
            return false
        }
    }
}
