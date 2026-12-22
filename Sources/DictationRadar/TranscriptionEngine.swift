import Foundation
import DictationCore
import TranscribeCpp

/// Owns the loaded model and its session. All engine work runs on one serial
/// queue, because a transcribe.cpp `Session` is single-threaded.
final class TranscriptionEngine: @unchecked Sendable {
    enum EngineError: Error, LocalizedError {
        case noModel
        var errorDescription: String? { "No model is loaded." }
    }

    /// Long lists slow the model down and make it guess listed words more often.
    private static let maxWords = 100

    private let queue = DispatchQueue(label: "dictation-radar.engine", qos: .userInitiated)
    private var model: Model?
    private var session: Session?
    private let pathLock = NSLock()
    private var _loadedPath: String?
    private var _languages: [String] = []
    /// The languages the loaded model itself says it has. Empty when unknown.
    /// The catalog can list fewer, because it says what the radar compares.
    var languages: [String] { pathLock.withLock { _languages } }
    /// The file the engine has loaded. Read from the main thread, written on the engine queue.
    var loadedPath: String? { pathLock.withLock { _loadedPath } }

    /// Load a GGUF model, replacing the current one only if the load succeeds.
    func load(path: String) async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            queue.async {
                do {
                    let newModel = try Model(path: path)
                    let newSession = try newModel.session()
                    self.session = nil
                    self.model = newModel
                    self.session = newSession
                    let languages = (try? newModel.capabilities.languages) ?? []
                    self.pathLock.withLock {
                        self._loadedPath = path
                        self._languages = languages
                    }
                    cont.resume()
                } catch {
                    cont.resume(throwing: error)
                }
            }
        }
    }

    /// Free the model before the process exits. The engine aborts in its own exit
    /// code when a model is still loaded, which macOS reports as a crash.
    /// Waits for running work, but not for long, so quitting never hangs.
    func unload(timeout: TimeInterval = 3) {
        let done = DispatchSemaphore(value: 0)
        queue.async {
            self.session = nil // before the model it belongs to
            self.model = nil
            self.pathLock.withLock { self._loadedPath = nil }
            done.signal()
        }
        _ = done.wait(timeout: .now() + timeout)
    }

    /// Transcribe 16 kHz mono float samples.
    func transcribe(_ pcm: [Float], language: String = "en") async throws -> String {
        try await transcribeNamingModel(pcm, language: language).text
    }

    /// Transcribe, and report the model file that actually ran. It is read on
    /// the engine queue, so a model load queued around it can't confuse it.
    /// `words` are expected words, for the models that accept them. `wordForWord`
    /// keeps filler words such as "um", for the models that can leave them out.
    /// A language the model doesn't have is replaced by one it does.
    func transcribeNamingModel(_ pcm: [Float], language: String = "en", words: [String] = [],
                               wordForWord: Bool = false) async throws -> (text: String, modelPath: String?) {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<(text: String, modelPath: String?), Error>) in
            queue.async {
                let path = self.pathLock.withLock { self._loadedPath }
                guard let session = self.session, let model = self.model else {
                    cont.resume(throwing: EngineError.noModel)
                    return
                }
                do {
                    var options = RunOptions(timestamps: .none,
                                             language: DictationLanguage.resolve(language, modelLanguages: self.languages))
                    // Cohere Transcribe 2 defaults to verbatim. Dictation usually wants clean text.
                    if model.supports(.transcriptStyle) {
                        options.transcriptStyle = wordForWord ? .verbatim : .clean
                    }
                    if !words.isEmpty, model.supports(.vocabulary) {
                        options.vocabulary = Array(words.prefix(Self.maxWords))
                        // A list the model rejects must not cost the user the dictation.
                        if let transcript = try? session.run(pcm, options: options) {
                            cont.resume(returning: (transcript.text, path))
                            return
                        }
                        options.vocabulary = []
                    }
                    let transcript = try session.run(pcm, options: options)
                    cont.resume(returning: (transcript.text, path))
                } catch {
                    cont.resume(throwing: error)
                }
            }
        }
    }
}
