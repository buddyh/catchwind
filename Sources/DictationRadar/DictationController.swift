import AppKit
import AVFoundation
import DictationCore

/// Connects the hotkey, microphone, engine, pill and inserter through one state machine.
@MainActor
final class DictationController: NSObject {
    private var machine = DictationStateMachine()
    private let hotkey = HotkeyMonitor()
    private let recorder = AudioRecorder()
    private let inserter: TextInserter
    /// The microphone level, for every view that draws it.
    let levels = VoiceLevels()
    private lazy var pill = RecordingPill(levels: levels)
    private let settings: SettingsStore
    let vocabulary = VocabularyCache(file: ModelLocator.vocabularyFile)
    let engine: TranscriptionEngine
    var isSwitchingModels: () -> Bool = { false }

    private var focusAtKeyDown: FocusSnapshot?
    /// The session that something other than the user ended. Its text goes to
    /// the clipboard instead of being pasted.
    private var interruptedSession: UInt64?
    /// Why a session was interrupted, when the usual words don't explain it.
    private var interruptionNotice: (session: UInt64, text: String)?
    private var limitTask: Task<Void, Never>?
    /// The chosen microphone wasn't available, so the default one is recording.
    private var onDefaultMicrophone = false
    /// Audio length and transcription time of the latest transcript, kept
    /// until its session reaches the insert step.
    private var lastMeasure: (session: UInt64, seconds: Double, ms: Double, modelPath: String?)?

    /// Called after every state change, so the menu can show what's happening.
    var onStateChange: ((DictationStateMachine.State) -> Void)?
    /// Runs before each insert, for anything that must be out of the way first.
    var beforeInsert: (() async -> Void)?
    /// Called with a timing line after each transcription (for the menu and logs).
    var onTiming: ((String) -> Void)?
    /// Called once per transcript that goes on to be inserted, with the
    /// trimmed text, the audio length in seconds and the transcription time in
    /// milliseconds. Called whether or not the paste then succeeds.
    /// Text, audio seconds, milliseconds, and the path of the model file
    /// that produced it.
    var onTranscript: ((String, Double, Double, String?) -> Void)?

    init(engine: TranscriptionEngine, settings: SettingsStore = .shared) {
        self.engine = engine
        self.settings = settings
        self.inserter = TextInserter(settings: settings)
        super.init()
        hotkey.onPress = { [weak self] in self?.send(.hotkeyDown) }
        hotkey.onRelease = { [weak self] held in self?.send(.hotkeyUp(heldFor: held)) }
        hotkey.onCancel = { [weak self] in self?.send(.cancel) }
        hotkey.onLatch = { [weak self] in self?.latched() }
        hotkey.isDictating = { [weak self] in self?.machine.state != .idle }
        let pill = self.pill
        recorder.onLevel = { rms in
            Task { @MainActor in pill.setLevel(rms: rms) }
        }
        recorder.onLost = { [weak self] in
            self?.interrupt(notice: "The microphone was disconnected.")
        }
        hotkey.isRecording = { [weak self] in self?.isRecording ?? false }
        applySettings()
        observeInterruptions()
    }

    private var isRecording: Bool {
        if case .recording = machine.state { return true }
        return false
    }

    /// True while recording goes on without the key held, after a double tap.
    var isHandsFree: Bool { isRecording && hotkey.isHandsFree }

    /// Capture the destination before the status menu takes the keyboard.
    func menuPasteTarget() -> FocusSnapshot? {
        guard let target = TextInserter.focusForMenu(), !target.isSecureField,
              target.processID != ProcessInfo.processInfo.processIdentifier else { return nil }
        return target
    }

    /// Manual recovery uses the same focus and clipboard checks and never creates a second history entry.
    func pasteAgain(_ text: String, target: FocusSnapshot) async {
        await beforeInsert?()
        guard machine.state == .idle else { flash("Finish dictating before pasting again"); return }
        switch await inserter.insert(text, startedIn: target, explicitPaste: true) {
        case .pasted: break
        case .leftOnClipboard(let message), .refused(let message), .copyFailed(let message): flash(message)
        }
    }

    /// Pick up the chosen hotkey and mode. A recording in progress ends when
    /// the key or mode changes, since its release would never come.
    func applySettings() {
        let key = settings.hotkey, mode = settings.hotkeyMode
        guard key != hotkey.hotkey || mode != hotkey.mode else { return }
        interrupt()
        hotkey.configure(hotkey: key, mode: mode)
    }

    @discardableResult
    func startHotkey() -> Bool { hotkey.start() }

    /// False once macOS stopped sending key events, for example because the
    /// Accessibility permission was taken away.
    var isHotkeyHealthy: Bool { hotkey.isHealthy }

    /// End any dictation and stop listening for keys. `startHotkey` starts again.
    func stopHotkey() {
        interrupt()
        hotkey.stop()
    }

    /// Ignore the hotkey while the user records a new shortcut.
    func setHotkeySuspended(_ suspended: Bool) {
        if suspended { interrupt() }
        hotkey.isSuspended = suspended
    }

    // MARK: Ending dictation without the hotkey

    /// Stop recording, then transcribe and paste, as the hotkey would.
    func finishDictation() {
        guard isRecording else { return }
        hotkey.finish()
    }

    /// Throw the recording away, as Escape does.
    func cancelDictation() {
        guard isRecording else { return }
        hotkey.forgetPress()
        send(.cancel)
    }

    /// Turn the microphone off because something other than the user ended
    /// dictation. What was said so far is transcribed to the clipboard, and
    /// never pasted. Taps are discarded as usual.
    private func interrupt(notice: String? = nil) {
        guard case let .recording(session) = machine.state else { return }
        interruptedSession = session
        if let notice { interruptionNotice = (session, notice) }
        hotkey.finish()
        if isRecording { send(.cancel) } // the tracker had lost track of it
    }

    /// Turn the microphone off if it is still on with no key held when the time
    /// is up, because the user may have walked away.
    private func startTimeLimit(session: UInt64) {
        limitTask?.cancel()
        guard let seconds = settings.handsFreeLimit.seconds else { return }
        limitTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self, machine.state == .recording(session: session),
                  hotkey.mode == .toggle || hotkey.isHandsFree else { return }
            interrupt(notice: "Hands-free time limit reached.")
        }
    }

    private func notice(for session: UInt64) -> String? {
        interruptionNotice?.session == session ? interruptionNotice?.text : nil
    }

    private func playSound(_ name: String) {
        if settings.playSounds { NSSound(named: name)?.play() }
    }

    /// The user can't see or stop a recording while the Mac sleeps, is locked
    /// or shows another account.
    private func observeInterruptions() {
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            workspace.addObserver(self, selector: #selector(systemInterrupted), name: name, object: nil)
        }
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            workspace.addObserver(self, selector: #selector(systemResumed), name: name, object: nil)
        }
        let distributed = DistributedNotificationCenter.default()
        distributed.addObserver(self, selector: #selector(systemInterrupted), name: Notification.Name("com.apple.screenIsLocked"),
                                object: nil, suspensionBehavior: .deliverImmediately)
        distributed.addObserver(self, selector: #selector(systemResumed), name: Notification.Name("com.apple.screenIsUnlocked"),
                                object: nil, suspensionBehavior: .deliverImmediately)
    }

    @objc private func systemInterrupted() {
        // Text still on its way must not be pasted or refused on the lock screen.
        if case let .transcribing(session) = machine.state { interruptedSession = session }
        interrupt()
    }

    /// Keys released on the lock screen were never seen here. Start afresh, so
    /// the first press works.
    @objc private func systemResumed() {
        if !isRecording { hotkey.forgetPress() }
    }

    private func latched() {
        guard isRecording else { return }
        pill.show(.handsFree(stopKey: settings.hotkey.label, onDefaultMicrophone: onDefaultMicrophone))
        onStateChange?(machine.state)
    }

    /// Messages that arrived while dictating, shown once dictation ends.
    private var pendingFlashes: [String] = []
    private var pendingTask: Task<Void, Never>?

    /// Show a short message in the pill. While dictating, the pill shows the
    /// recording state instead, and the message waits until dictation ends.
    func flash(_ message: String) {
        if machine.state == .idle, pendingFlashes.isEmpty {
            pill.flash(message)
        } else {
            pendingFlashes.append(message)
            if machine.state == .idle { schedulePendingFlashes() }
        }
    }

    /// Show waiting messages after the pill has had time to show dictation's
    /// own result (an error or a clipboard notice), and only while idle.
    private func schedulePendingFlashes() {
        guard !pendingFlashes.isEmpty, pendingTask == nil else { return }
        pendingTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard let self else { return }
            self.pendingTask = nil
            guard self.machine.state == .idle, !self.pendingFlashes.isEmpty else { return }
            self.pill.flash(self.pendingFlashes.joined(separator: "\n"), seconds: 4)
            self.pendingFlashes.removeAll()
        }
    }

    private func send(_ event: DictationStateMachine.Event) {
        let effect = machine.handle(event)
        onStateChange?(machine.state)
        if event == .cancel { pill.hide() }
        perform(effect)
        if machine.state == .idle { schedulePendingFlashes() }
    }

    private func perform(_ effect: DictationStateMachine.Effect) {
        switch effect {
        case .none:
            break

        case let .startRecording(session):
            let switching = isSwitchingModels()
            guard !switching, engine.loadedPath != nil else {
                machine.handle(.cancel)
                onStateChange?(machine.state)
                pill.flash(switching ? "Switching models, try again in a moment" : "No model loaded")
                return
            }
            guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
                machine.handle(.cancel)
                onStateChange?(machine.state)
                pill.flash("Allow the microphone in Settings → Permissions")
                return
            }
            focusAtKeyDown = inserter.snapshotFocus()
            do {
                onDefaultMicrophone = try !recorder.start(microphone: settings.microphoneID)
                playSound("Tink")
                pill.show(.listening(onDefaultMicrophone: onDefaultMicrophone))
                startTimeLimit(session: session)
            } catch {
                machine.handle(.cancel)
                onStateChange?(machine.state)
                pill.flash("Microphone unavailable")
            }

        case .discardRecording:
            limitTask?.cancel()
            _ = recorder.stop()
            playSound("Pop")
            pill.hide()

        case let .stopRecordingAndTranscribe(session):
            limitTask?.cancel()
            let pcm = recorder.stop()
            playSound("Pop")
            pill.show(.transcribing)
            let seconds = Double(pcm.count) / 16_000
            let vocabulary = vocabulary.current()
            Task {
                let started = ContinuousClock.now
                do {
                    let (raw, modelPath) = try await engine.transcribeNamingModel(
                        pcm, language: settings.language, words: vocabulary.words, wordForWord: settings.wordForWord)
                    // Off the main thread, because a huge list takes a while on a long text.
                    let text = await Task.detached(priority: .userInitiated) { vocabulary.corrected(raw) }.value
                    let ms = (ContinuousClock.now - started) / .milliseconds(1)
                    onTiming?(String(format: "%.1f s of audio in %.0f ms", seconds, ms))
                    lastMeasure = (session, seconds, ms, modelPath)
                    send(.transcriptReady(session: session, text: text))
                    if machine.state == .idle { // nothing was said
                        if let notice = notice(for: session) { pill.flash(notice) } else { pill.hide() }
                    }
                } catch {
                    send(.transcriptionFailed(session: session))
                }
            }

        case let .insert(session, text):
            pill.hide()
            let measure = lastMeasure?.session == session ? lastMeasure : nil
            lastMeasure = nil
            let start = focusAtKeyDown
            let interrupted = interruptedSession == session
            Task {
                await beforeInsert?()
                // Record as soon as the text is accepted, not after the clipboard
                // restore wait, so a Clear History in that wait stays cleared.
                // Text refused for a password field or secure input is never
                // kept anywhere, including the history.
                let outcome = await inserter.insert(text, startedIn: start, interrupted: interrupted) { [weak self] in
                    guard let measure else { return }
                    self?.onTranscript?(text, measure.seconds, measure.ms, measure.modelPath)
                }
                switch outcome {
                case .pasted: break
                case let .leftOnClipboard(reason):
                    pill.flash(notice(for: session).map { "\($0) The text is on the clipboard." } ?? reason)
                case let .refused(reason), let .copyFailed(reason): pill.flash(reason)
                }
                send(.insertionFinished(session: session))
            }

        case let .showError(message):
            pill.flash(message)
        }
    }
}
