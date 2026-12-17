import AppKit
import AVFoundation
import DictationCore

/// Connects the hotkey, microphone, engine, pill and inserter through one state machine.
@MainActor
final class DictationController {
    private var machine = DictationStateMachine()
    private let hotkey = HotkeyMonitor()
    private let recorder = AudioRecorder()
    private let inserter: TextInserter
    private let pill = RecordingPill()
    private let settings: SettingsStore
    let engine: TranscriptionEngine

    private var focusAtKeyDown: FocusSnapshot?
    /// Audio length and transcription time of the latest transcript, kept
    /// until its session reaches the insert step.
    private var lastMeasure: (session: UInt64, seconds: Double, ms: Double, modelPath: String?)?

    /// Called after every state change, so the menu can show what's happening.
    var onStateChange: ((DictationStateMachine.State) -> Void)?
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
        hotkey.onPress = { [weak self] in self?.send(.hotkeyDown) }
        hotkey.onRelease = { [weak self] held in self?.send(.hotkeyUp(heldFor: held)) }
        hotkey.onCancel = { [weak self] in self?.send(.cancel) }
        hotkey.isDictating = { [weak self] in self?.machine.state != .idle }
        let pill = self.pill
        recorder.onLevel = { rms in
            Task { @MainActor in pill.setLevel(rms: rms) }
        }
        hotkey.isRecording = { [weak self] in
            if case .recording = self?.machine.state { return true }
            return false
        }
        applySettings()
    }

    /// Pick up the chosen hotkey and mode. A recording in progress is
    /// discarded when the key or mode changes, since its release would never come.
    func applySettings() {
        let choice = settings.hotkey, mode = settings.hotkeyMode
        guard choice != hotkey.choice || mode != hotkey.mode else { return }
        hotkey.configure(choice: choice, mode: mode)
        if case .recording = machine.state { send(.cancel) }
    }

    @discardableResult
    func startHotkey() -> Bool { hotkey.start() }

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

        case .startRecording:
            guard engine.loadedPath != nil else {
                machine.handle(.cancel)
                onStateChange?(machine.state)
                pill.flash("No model loaded")
                return
            }
            focusAtKeyDown = inserter.snapshotFocus()
            do {
                try recorder.start()
                pill.show(.listening)
            } catch {
                machine.handle(.cancel)
                onStateChange?(machine.state)
                pill.flash("Microphone unavailable")
            }

        case .discardRecording:
            _ = recorder.stop()
            pill.hide()

        case let .stopRecordingAndTranscribe(session):
            let pcm = recorder.stop()
            pill.show(.transcribing)
            let seconds = Double(pcm.count) / 16_000
            let modelPath = engine.loadedPath // the model this audio goes to, even if a switch follows
            Task {
                let started = ContinuousClock.now
                do {
                    let text = try await engine.transcribe(pcm)
                    let ms = (ContinuousClock.now - started) / .milliseconds(1)
                    onTiming?(String(format: "%.1f s of audio in %.0f ms", seconds, ms))
                    lastMeasure = (session, seconds, ms, modelPath)
                    send(.transcriptReady(session: session, text: text))
                    if machine.state == .idle { pill.hide() }
                } catch {
                    send(.transcriptionFailed(session: session))
                }
            }

        case let .insert(session, text):
            pill.hide()
            let measure = lastMeasure?.session == session ? lastMeasure : nil
            lastMeasure = nil
            let start = focusAtKeyDown
            Task {
                // Record as soon as the text is accepted, not after the clipboard
                // restore wait, so a Clear History in that wait stays cleared.
                // Text refused for a password field or secure input is never
                // kept anywhere, including the history.
                let outcome = await inserter.insert(text, startedIn: start) { [weak self] in
                    guard let measure else { return }
                    self?.onTranscript?(text, measure.seconds, measure.ms, measure.modelPath)
                }
                switch outcome {
                case .pasted: break
                case let .leftOnClipboard(reason): pill.flash(reason)
                case let .refused(reason): pill.flash(reason)
                }
                send(.insertionFinished(session: session))
            }

        case let .showError(message):
            pill.flash(message)
        }
    }
}
