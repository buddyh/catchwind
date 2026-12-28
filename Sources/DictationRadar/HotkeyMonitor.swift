import AppKit
import CoreGraphics
import DictationCore

/// Dictation hotkey (any `Hotkey`, hold or toggle), with Escape to cancel.
///
/// Uses a session event tap, which needs the Accessibility permission. The
/// key and mode decisions live in `HotkeyTracker`; this class only feeds it
/// events and the time. `configure` changes the key or mode without
/// restarting the tap.
@MainActor
final class HotkeyMonitor {
    var onPress: (() -> Void)?
    var onRelease: ((TimeInterval) -> Void)?
    var onLatch: (() -> Void)?
    var onCancel: (() -> Void)?
    /// Set by the controller so Escape is swallowed only while dictation is active.
    var isDictating: () -> Bool = { false }
    /// Set by the controller so a press stops only a running recording.
    var isRecording: () -> Bool = { false }

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var tracker = HotkeyTracker()
    private var timer: Timer?
    private var isWatchingRelease = false
    private var clicksAtPress: UInt32 = 0
    /// The keyboard state has shown the hotkey down during this press, so it
    /// can be trusted to show the release too. Some remapped keys never show.
    private var sawKeyDown = false

    var hotkey: Hotkey { tracker.hotkey }
    var mode: HotkeyMode { tracker.mode }
    var isHandsFree: Bool { tracker.isHandsFree }

    /// While true, key events pass by untouched. End any dictation first.
    var isSuspended = false {
        didSet {
            guard isSuspended != oldValue else { return }
            tracker.reset(currentFlags: Self.currentFlags)
            updateTimer()
        }
    }

    /// Use a different key or mode from the next event on.
    func configure(hotkey: Hotkey, mode: HotkeyMode) {
        guard hotkey != tracker.hotkey || mode != tracker.mode else { return }
        tracker.configure(hotkey: hotkey, mode: mode, currentFlags: Self.currentFlags)
        updateTimer()
    }

    /// End dictation as if the hotkey had stopped it.
    func finish() {
        let action = tracker.finish(now: Self.now, currentFlags: Self.currentFlags)
        perform(action)
        updateTimer()
    }

    /// Forget a press in progress, when dictation was cancelled another way.
    func forgetPress() {
        tracker.reset(currentFlags: Self.currentFlags)
        updateTimer()
    }

    /// Returns false if the tap could not be created (no Accessibility permission).
    @discardableResult
    func start() -> Bool {
        guard tap == nil else { return true }
        let mask = [CGEventType.flagsChanged, .keyDown, .keyUp].reduce(0) { $0 | (1 << $1.rawValue) }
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
        tracker.reset(currentFlags: Self.currentFlags)
        return true
    }

    /// Remove the tap. Without the permission a leftover tap can hold up typing.
    func stop() {
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        tap = nil
        source = nil
        tracker.reset()
        updateTimer()
    }

    /// Whether the tap is installed and on. Turns it back on if macOS paused it.
    var isHealthy: Bool {
        guard let tap, CFMachPortIsValid(tap) else { return false }
        if !CGEvent.tapIsEnabled(tap: tap) { resumeTap(tap) }
        return CGEvent.tapIsEnabled(tap: tap)
    }

    /// Events may have been lost while the tap was off, the release included.
    private func resumeTap(_ tap: CFMachPort) {
        CGEvent.tapEnable(tap: tap, enable: true)
        if tracker.isKeyDown, sawKeyDown, !isPhysicallyDown {
            perform(tracker.releaseWasMissed(isRecording: isRecording(), now: Self.now))
        }
        updateTimer()
    }

    /// Returns true when the event should be swallowed.
    private func handle(type: CGEventType, event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { resumeTap(tap) }
            return false
        }
        guard !isSuspended else { return false }

        let now = Self.time(of: event)
        perform(tracker.expireTap(now: now))
        defer { updateTimer() }
        let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
        let wasDown = tracker.isKeyDown
        if wasDown, Self.clickCount != clicksAtPress { tracker.mouseClicked() }

        switch type {
        case .flagsChanged:
            let action = tracker.flagsChanged(keyCode: keyCode, flags: event.flags.rawValue,
                                              isRecording: isRecording(), isDictating: isDictating(), now: now)
            notePress(wasDown: wasDown)
            perform(action)
            return false

        case .keyDown:
            let result = tracker.keyDown(keyCode: keyCode, flags: event.flags.rawValue,
                                         isRepeat: event.getIntegerValueField(.keyboardEventAutorepeat) != 0,
                                         isRecording: isRecording(), isDictating: isDictating(), now: now)
            notePress(wasDown: wasDown)
            perform(result.action)
            return result.swallow

        case .keyUp:
            let result = tracker.keyUp(keyCode: keyCode, isRecording: isRecording(), now: now)
            perform(result.action)
            return result.swallow

        default:
            return false
        }
    }

    /// Look at the keyboard before the microphone starts, which can take a while.
    private func notePress(wasDown: Bool) {
        guard tracker.isKeyDown else { return }
        if !wasDown {
            sawKeyDown = false
            clicksAtPress = Self.clickCount
        }
        // The event itself proves that a modifier combination is down.
        if case let .custom(shortcut) = tracker.hotkey, shortcut.keyCode == nil { sawKeyDown = true }
        if !sawKeyDown { sawKeyDown = isPhysicallyDown }
    }

    private func perform(_ action: HotkeyTracker.Action) {
        switch action {
        case .none: break
        case .press: onPress?()
        case let .release(held): onRelease?(held)
        case .latch: onLatch?()
        case .cancel: onCancel?()
        }
    }

    // MARK: Timer

    /// Run a timer only while the tracker waits for something: the end of the
    /// double-tap window, or a release that could get lost.
    private func updateTimer() {
        // Key repeats arrive faster than the check, and must not put it off.
        if isWatchingRelease, timer?.isValid == true, tracker.needsRelease { return }
        isWatchingRelease = false
        timer?.invalidate()
        timer = nil
        if let deadline = tracker.tapDeadline {
            // A little late, so a second tap that is already on its way wins.
            let wait = max(0, deadline.timeIntervalSince(Self.now)) + 0.05
            schedule(after: wait) { $0.perform($0.tracker.expireTap(now: max(deadline, Self.now))) }
        } else if tracker.needsRelease {
            isWatchingRelease = true
            schedule(after: 0.25) { $0.checkForMissedRelease() }
        }
    }

    private func schedule(after wait: TimeInterval, _ body: @escaping @MainActor (HotkeyMonitor) -> Void) {
        let timer = Timer(timeInterval: wait, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.timer = nil
                body(self)
                self.updateTimer()
            }
        }
        RunLoop.main.add(timer, forMode: .common) // also while a menu is open
        self.timer = timer
    }

    /// Password fields and a paused tap can hide the release event. The
    /// keyboard state still shows it, so the microphone doesn't stay on.
    private func checkForMissedRelease() {
        if isPhysicallyDown {
            sawKeyDown = true
        } else if sawKeyDown {
            perform(tracker.releaseWasMissed(isRecording: isRecording(), now: Self.now))
        }
    }

    // MARK: Keyboard state and time

    private static var currentFlags: UInt64 { CGEventSource.flagsState(.combinedSessionState).rawValue }

    /// Mouse presses so far. Read from a counter, so the tap doesn't have to
    /// sit in the way of every click.
    private static var clickCount: UInt32 {
        [CGEventType.leftMouseDown, .rightMouseDown, .otherMouseDown].reduce(0) {
            $0 &+ CGEventSource.counterForEventType(.combinedSessionState, eventType: $1)
        }
    }

    private var isPhysicallyDown: Bool {
        func isDown(_ keyCode: Int64) -> Bool {
            // The hardware state also covers a key whose events this tap swallows.
            CGEventSource.keyState(.hidSystemState, key: CGKeyCode(keyCode))
                || CGEventSource.keyState(.combinedSessionState, key: CGKeyCode(keyCode))
        }
        switch tracker.hotkey {
        case let .preset(choice): return isDown(choice.keyCode)
        case let .custom(shortcut):
            if let keyCode = shortcut.keyCode { return isDown(keyCode) }
            let flags = Self.currentFlags | CGEventSource.flagsState(.hidSystemState).rawValue
            return shortcut.modifiers.isSubset(of: ShortcutModifiers(flags: flags))
        }
    }

    /// Time since startup, as a Date. Unlike the wall clock it never jumps.
    private static var now: Date { Date(timeIntervalSinceReferenceDate: ProcessInfo.processInfo.systemUptime) }

    /// When the key actually moved. Starting the microphone can hold up the
    /// main thread, and a late event must not make a tap look like a hold.
    private static func time(of event: CGEvent) -> Date {
        let now = Self.now
        guard let stamp = NSEvent(cgEvent: event)?.timestamp else { return now }
        let date = Date(timeIntervalSinceReferenceDate: stamp)
        // Events made by other apps may carry no usable time.
        return (now - 5...now).contains(date) ? date : now
    }
}
