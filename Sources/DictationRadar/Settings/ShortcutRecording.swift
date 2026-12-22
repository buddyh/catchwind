import AppKit
import Carbon.HIToolbox
import Observation
import DictationCore

/// Listens for a new shortcut while the user records one in Settings.
///
/// It sees key events only while the Settings window is in front, and keeps those events from doing anything else. Recording
/// ends on capture, Escape, Cancel, or when the window stops being in front.
@MainActor
@Observable
final class ShortcutRecording {
    private(set) var isRecording = false
    /// The modifiers held right now, for the live preview.
    private(set) var held: ShortcutModifiers = []
    private(set) var problem: CustomShortcut.Problem?

    /// Set by the app: the current hotkey must not start dictation meanwhile.
    @ObservationIgnored var setHotkeySuspended: (Bool) -> Void = { _ in }

    @ObservationIgnored private var recorder = ShortcutRecorder()
    @ObservationIgnored private var monitor: Any?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var systemShortcutsToken: UnsafeMutableRawPointer?
    @ObservationIgnored private var onCapture: (Hotkey) -> Void = { _ in }

    func start(onCapture: @escaping (Hotkey) -> Void) {
        guard !isRecording else { return }
        self.onCapture = onCapture
        recorder = ShortcutRecorder(system: SystemShortcuts.enabled(),
                                    heldFlags: UInt64(NSEvent.modifierFlags.rawValue))
        held = []
        problem = nil
        isRecording = true
        setHotkeySuspended(true)
        // Let shortcuts such as Command-Space reach this window, so the user
        // gets a reason instead of Spotlight. macOS undoes this if the app quits.
        // Without the Accessibility permission it has no effect: the shortcut
        // then does its usual job, and recording ends if that takes the focus.
        systemShortcutsToken = PushSymbolicHotKeyMode(OptionBits(kHIHotKeyModeAllDisabled))
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] event in
            guard let self, self.isRecording else { return event }
            self.handle(event)
            return nil
        }
        for name in [NSWindow.didResignKeyNotification, NSApplication.didResignActiveNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.cancel() }
            })
        }
    }

    func cancel() {
        guard isRecording else { return }
        isRecording = false
        held = []
        problem = nil
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        if let systemShortcutsToken { PopSymbolicHotKeyMode(systemShortcutsToken) }
        systemShortcutsToken = nil
        setHotkeySuspended(false)
    }

    private func handle(_ event: NSEvent) {
        let keyCode = Int64(event.keyCode), flags = UInt64(event.modifierFlags.rawValue)
        let outcome = event.type == .keyDown
            ? recorder.keyDown(keyCode: keyCode, flags: flags, isRepeat: event.isARepeat)
            : recorder.flagsChanged(keyCode: keyCode, flags: flags)
        held = recorder.held
        switch outcome {
        case .waiting: break
        case let .rejected(reason): problem = reason
        case .cancelled: cancel()
        case let .captured(hotkey):
            // Save first: the hotkey is still suspended, so it can't fire on this press.
            onCapture(hotkey)
            cancel()
        }
    }

    /// For design snapshots only.
    func showSample(held: ShortcutModifiers, problem: CustomShortcut.Problem?) {
        isRecording = true
        self.held = held
        self.problem = problem
    }
}
