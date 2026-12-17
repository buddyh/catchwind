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
    private let model: AppModel
    private let store: VoiceSampleStore
    private let audio = AudioRecorder()

    init(model: AppModel, store: VoiceSampleStore) {
        self.model = model
        self.store = store
    }

    func refresh() {
        let recorded = Set(store.samples().map(\.prompt))
        if model.voiceRecorded != recorded { model.voiceRecorded = recorded }
    }

    func start(prompt: Int) {
        guard model.voiceRecordingPrompt == nil else { return }
        model.voiceMessage = nil
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
            model.voiceMessage = "Allow microphone access first (Settings > Permissions)."
            return
        }
        do {
            try audio.start()
            model.voiceRecordingPrompt = prompt
        } catch {
            model.voiceMessage = (error as? LocalizedError)?.errorDescription ?? "Couldn't start recording."
        }
    }

    func stop() {
        guard let prompt = model.voiceRecordingPrompt else { return }
        let pcm = audio.stop()
        model.voiceRecordingPrompt = nil
        do {
            try store.save(prompt: prompt, pcm: pcm)
        } catch {
            model.voiceMessage = (error as? LocalizedError)?.errorDescription ?? "Couldn't save the recording."
        }
        refresh()
    }

    func deleteAll() {
        if model.voiceRecordingPrompt != nil { _ = audio.stop(); model.voiceRecordingPrompt = nil }
        do {
            try store.deleteAll()
            model.voiceMessage = nil
        } catch {
            model.voiceMessage = "Couldn't delete the recordings. Remove the Voice folder in Finder."
        }
        refresh()
    }
}
