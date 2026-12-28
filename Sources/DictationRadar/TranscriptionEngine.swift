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

    private let queue = DispatchQueue(label: "dictation-radar.engine", qos: .userInitiated)
    private var recognizer: (any LocalRecognizer)?
    private let pathLock = NSLock()
    private var _loadedPath: String?
    private var _languages: [String] = []
    private var _maxAudioMs: Int64 = 0
    /// A non-positive limit means the session specifies no fixed audio cap.
    var maxAudioMs: Int64 { pathLock.withLock { _maxAudioMs } }
    /// The languages the loaded model itself says it has. Empty when unknown.
    /// The catalog can list fewer, because it says what the radar compares.
    var languages: [String] { pathLock.withLock { _languages } }
    /// The file the engine has loaded. Read from the main thread, written on the engine queue.
    var loadedPath: String? { pathLock.withLock { _loadedPath } }

    /// Keep the current recognizer usable until the replacement has loaded.
    func load(path: String) async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            queue.async {
                do {
                    let next = try Self.open(path: path)
                    self.replace(with: next, path: path)
                    cont.resume()
                } catch {
                    cont.resume(throwing: error)
                }
            }
        }
    }

    private func replace(with next: any LocalRecognizer, path: String) {
        recognizer = next
        pathLock.withLock {
            _loadedPath = path
            _languages = next.languages
            _maxAudioMs = next.maxAudioMs
        }
    }

    /// The first Core ML load can take a minute. Build it on a different queue
    /// so the current recognizer can keep handling dictation in the meantime.
    final class Prepared: @unchecked Sendable {
        fileprivate let path: String
        fileprivate let recognizer: any LocalRecognizer

        fileprivate init(path: String) throws {
            self.path = path
            self.recognizer = try TranscriptionEngine.open(path: path)
        }
    }

    static func prepare(path: String) async throws -> Prepared {
        try await Task.detached(priority: .userInitiated) { try Prepared(path: path) }.value
    }

    func activate(_ prepared: Prepared) async {
        await withCheckedContinuation { done in
            queue.async {
                self.replace(with: prepared.recognizer, path: prepared.path)
                done.resume()
            }
        }
    }

    private static func open(path: String) throws -> any LocalRecognizer {
        switch SpeechBackend(rawValue: (path as NSString).pathExtension.lowercased()) {
        case .transcribe: try GGUFRecognizer(path: path)
        case .phonon: try PhononRecognizer(path: path)
        case .sherpa: try SherpaRecognizer(path: path)
        case .mlx: try MLXRecognizer(path: path)
        case nil: throw ModelImportError.failedProbe
        }
    }

    /// Free the model before the process exits. The engine aborts in its own exit
    /// code when a model is still loaded, which macOS reports as a crash.
    /// Waits for running work, but not for long, so quitting never hangs.
    func unload(timeout: TimeInterval = 3) {
        let done = DispatchSemaphore(value: 0)
        releaseModel { done.signal() }
        _ = done.wait(timeout: .now() + timeout)
    }

    /// Tests own a temporary engine. Keep their quit gate open until Metal has
    /// actually released it, including when the caller has been cancelled.
    func unloadAndWait() async {
        await withCheckedContinuation { finished in
            releaseModel { finished.resume() }
        }
    }

    private func releaseModel(completion: @escaping @Sendable () -> Void) {
        queue.async {
            self.recognizer = nil
            self.pathLock.withLock {
                self._loadedPath = nil
                self._languages = []
                self._maxAudioMs = 0
            }
            completion()
        }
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
                guard let recognizer = self.recognizer else {
                    cont.resume(throwing: EngineError.noModel)
                    return
                }
                do {
                    let resolved = DictationLanguage.resolve(language, modelLanguages: recognizer.languages)
                    let text = try Self.recognize(pcm, limitMs: recognizer.maxAudioMs, language: resolved) { audio in
                        try recognizer.transcribe(audio, language: resolved, words: words, wordForWord: wordForWord)
                    }
                    cont.resume(returning: (text, path))
                } catch {
                    cont.resume(throwing: error)
                }
            }
        }
    }

    /// Preserve normal one-shot dictation. Split long holds and hands-free recordings only
    /// when necessary. A prompt can make the real limit smaller than the advertised one.
    static func recognize(_ pcm: [Float], limitMs: Int64, language: String?,
                          run: ([Float]) throws -> String) throws -> String {
        let durationMs = Int64((pcm.count + 15) / 16)
        var bound = limitMs
        if bound <= 0 || durationMs <= bound {
            do { return try run(pcm) }
            catch TranscribeError.inputTooLong where durationMs > 1_000 { bound = durationMs / 2 }
            catch TranscribeError.outputTruncated where durationMs > 1_000 { bound = durationMs / 2 }
        }
        var window = SpeechWindow(maxAudioMs: bound)
        var words: [String] = []
        for start in stride(from: 0, to: pcm.count, by: SpeechWindow.rate) {
            let end = min(pcm.count, start + SpeechWindow.rate)
            window.append(Array(pcm[start..<end]))
            while let section = window.take(final: end == pcm.count) {
                let part = try recognize(section, limitMs: bound, language: language, run: run)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !part.isEmpty { words.append(part) }
            }
        }
        return words.joined(separator: ["zh", "yue", "ja", "th"].contains(language ?? "") ? "" : " ")
    }
}
