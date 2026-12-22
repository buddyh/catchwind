import AVFoundation
import DictationCore

/// Records the user's voice samples from Settings > Radar. Each recording
/// is saved to `ModelLocator.voiceDirectory` and used only by Download and
/// Test, on this Mac.
extension AppModelBinder {
    func bindVoice() {
        let recorder = VoiceSampleRecorder(model: model, store: ABTester.voiceStore)
        model.startVoiceRecording = { index in recorder.start(prompt: index) }
        model.stopVoiceRecording = { recorder.stop() }
        model.deleteVoiceRecordings = { recorder.deleteAll() }
        recorder.refresh()
    }
}

@MainActor
final class VoiceSampleRecorder {
    /// A sentence takes about 5 seconds. Anything past this was left running.
    static let maximumSeconds = 30.0

    private let model: AppModel
    private let store: VoiceSampleStore
    private let audio = AudioRecorder()
    private var limit: Task<Void, Never>?

    init(model: AppModel, store: VoiceSampleStore) {
        self.model = model
        self.store = store
        audio.onLost = { [weak self] in
            // A cut-off sentence must not replace a good recording.
            self?.discard()
            self?.model.voiceMessage = "The microphone was disconnected. Record this sentence again."
        }
    }

    func refresh() {
        let recorded = Set(store.samples().map(\.prompt))
        if model.voiceRecorded != recorded { model.voiceRecorded = recorded }
        if model.voiceHasFiles != store.hasFiles { model.voiceHasFiles = store.hasFiles }
    }

    func start(prompt: Int) {
        guard model.voiceRecordingPrompt == nil else { return }
        model.voiceMessage = nil
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
            model.voiceMessage = "Allow microphone access first (Settings > Permissions)."
            return
        }
        do {
            if try !audio.start(microphone: model.settings.microphoneID) {
                model.voiceMessage = "\(model.settings.microphoneName ?? "The chosen microphone") isn't available, so the default microphone is recording."
            }
            model.voicePromptIndex = prompt
            model.voiceRecordingPrompt = prompt
            limit = Task { [weak self] in
                try? await Task.sleep(for: .seconds(Self.maximumSeconds))
                guard !Task.isCancelled, let self, self.model.voiceRecordingPrompt == prompt else { return }
                self.stop()
                if self.model.voiceMessage == nil {
                    self.model.voiceMessage = "Recording stopped after \(Int(Self.maximumSeconds)) seconds."
                }
            }
        } catch {
            model.voiceMessage = (error as? LocalizedError)?.errorDescription ?? "Couldn't start recording."
        }
    }

    /// Saves the recording. On success, moves to the next sentence that has no recording yet.
    func stop() {
        guard let prompt = model.voiceRecordingPrompt else { return }
        limit?.cancel()
        limit = nil
        let pcm = audio.stop()
        model.voiceMessage = nil // it was about the recording that just ended
        model.voiceRecordingPrompt = nil
        do {
            try store.save(prompt: prompt, pcm: pcm)
            refresh()
            let next = prompt + 1
            if model.voicePrompts.indices.contains(next), !model.voiceRecorded.contains(next) {
                model.voicePromptIndex = next
            }
        } catch {
            model.voiceMessage = (error as? LocalizedError)?.errorDescription ?? "Couldn't save the recording."
            refresh()
        }
    }

    private func discard() {
        limit?.cancel()
        limit = nil
        _ = audio.stop()
        model.voiceRecordingPrompt = nil
    }

    func deleteAll() {
        if model.voiceRecordingPrompt != nil { discard() }
        do {
            try store.deleteAll()
            model.voiceMessage = nil
            model.voicePromptIndex = 0
        } catch {
            model.voiceMessage = "Couldn't delete the recordings. Remove the Voice folder in Finder."
        }
        refresh()
    }
}
