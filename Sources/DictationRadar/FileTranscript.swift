import DictationCore
import Foundation
import Observation

/// A disposable transcript. The file and its text are never added to dictation history.
@MainActor @Observable
final class FileTranscript: Identifiable {
    enum State: Equatable { case running, stopping, stopped, complete, failed(String) }

    let id = UUID()
    let url: URL
    let modelName: String
    let language: String
    let detectsLanguage: Bool
    private(set) var state: State = .running
    private(set) var elapsed = 0.0
    private(set) var duration: Double?
    private(set) var paragraphs: [MediaTranscriber.Update] = []
    private(set) var edited = false
    private var delivered: String?
    var showTimes = false
    @ObservationIgnored private var work: Task<Void, Never>?

    init(url: URL, modelName: String, language: String, detectsLanguage: Bool = false) {
        self.url = url
        self.modelName = modelName
        self.language = language
        self.detectsLanguage = detectsLanguage
    }

    var running: Bool { state == .running || state == .stopping }
    var hasUnsavedEdits: Bool { edited && delivered != text }

    /// Copy and Save both give the user a separate copy of this version.
    func markDelivered() { delivered = text }

    var text: String {
        paragraphs.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .map { showTimes ? "[\(Self.time($0.start))] \($0.text)" : $0.text }
            .joined(separator: "\n\n")
    }

    /// Keep time marks attached to their audio, even after editing the words.
    func correct(_ text: String, at index: Int) {
        guard !running, paragraphs.indices.contains(index), paragraphs[index].text != text else { return }
        paragraphs[index].text = text
        edited = true
    }

    static func time(_ value: Double) -> String {
        let n = Int(value)
        return n >= 3600 ? String(format: "%d:%02d:%02d", n / 3600, n / 60 % 60, n % 60)
            : String(format: "%d:%02d", n / 60, n % 60)
    }

    func start(engine: TranscriptionEngine, vocabulary: Vocabulary, wordForWord: Bool,
               finished: @escaping @MainActor () -> Void) {
        guard work == nil, state == .running else { return }
        let path = engine.loadedPath
        let language = self.language
        work = Task {
            defer { work = nil; finished() }
            do {
                try await MediaTranscriber.run(url, maxAudioMs: engine.maxAudioMs, recognize: { samples in
                    let result = try await engine.transcribeNamingModel(samples, language: language,
                        words: vocabulary.words, wordForWord: wordForWord)
                    guard result.modelPath == path else { throw MediaTranscriber.Failure.changedModel }
                    return vocabulary.corrected(result.text)
                }, update: { [weak self] value in await self?.receive(value) })
                try Task.checkCancellation()
                state = .complete
            } catch {
                if Task.isCancelled {
                    state = .stopped
                } else {
                    state = .failed((error as? MediaTranscriber.Failure)?.errorDescription
                        ?? "Couldn't finish transcribing this file. Try a different model or a shorter recording.")
                }
            }
        }
    }

    func stop() {
        guard state == .running else { return }
        state = .stopping
        work?.cancel()
    }

    /// The current native inference may finish after Swift cancellation.
    func stopAndWait() async {
        stop()
        await work?.value
    }

    private func receive(_ update: MediaTranscriber.Update) {
        guard state == .running else { return }
        elapsed = update.end
        duration = update.duration
        if !update.text.isEmpty { paragraphs.append(update) }
    }

    func save(to destination: URL) throws {
        guard destination.isFileURL, destination.pathExtension.lowercased() == "txt",
              !running, !text.isEmpty,
              url.resolvingSymlinksInPath() != destination.resolvingSymlinksInPath() else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        try (text + "\n").write(to: destination, atomically: true, encoding: .utf8)
        markDelivered()
    }
}
