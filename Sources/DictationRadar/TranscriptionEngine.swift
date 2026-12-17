import Foundation
import TranscribeCpp

/// Owns the loaded model and its session. All engine work runs on one serial
/// queue, because a transcribe.cpp `Session` is single-threaded.
final class TranscriptionEngine: @unchecked Sendable {
    enum EngineError: Error, LocalizedError {
        case noModel
        var errorDescription: String? { "No model is loaded." }
    }

    private let queue = DispatchQueue(label: "dictation-radar.engine", qos: .userInitiated)
    private var model: Model?
    private var session: Session?
    private let pathLock = NSLock()
    private var _loadedPath: String?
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
                    self.pathLock.withLock { self._loadedPath = path }
                    cont.resume()
                } catch {
                    cont.resume(throwing: error)
                }
            }
        }
    }

    /// Transcribe 16 kHz mono float samples.
    func transcribe(_ pcm: [Float], language: String = "en") async throws -> String {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<String, Error>) in
            queue.async {
                guard let session = self.session, let model = self.model else {
                    cont.resume(throwing: EngineError.noModel)
                    return
                }
                do {
                    var options = RunOptions(timestamps: .none, language: language)
                    // Cohere Transcribe 2 defaults to verbatim. Dictation wants clean text.
                    if model.supports(.transcriptStyle) {
                        options.transcriptStyle = .clean
                    }
                    let transcript = try session.run(pcm, options: options)
                    cont.resume(returning: transcript.text)
                } catch {
                    cont.resume(throwing: error)
                }
            }
        }
    }
}
