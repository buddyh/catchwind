import DictationCore
import TranscribeCpp

/// Every recognizer lives on the engine's serial queue. Audio is mono Float32 at 16 kHz.
protocol LocalRecognizer: AnyObject {
    var languages: [String] { get }
    var maxAudioMs: Int64 { get }
    func transcribe(_ pcm: [Float], language: String, words: [String], wordForWord: Bool) throws -> String
}

final class GGUFRecognizer: LocalRecognizer {
    private let model: Model
    private let session: Session
    let languages: [String]
    let maxAudioMs: Int64

    init(path: String) throws {
        let model = try Model(path: path)
        guard model.roles.contains(.asr) else { throw ModelImportError.failedProbe }
        self.model = model
        self.session = try model.session()
        self.languages = (try? model.capabilities.languages) ?? []
        self.maxAudioMs = session.limits.effectiveMaxAudioMs
    }

    func transcribe(_ pcm: [Float], language: String, words: [String], wordForWord: Bool) throws -> String {
        var options = RunOptions(timestamps: .none, language: language)
        // Cohere Transcribe 2 defaults to verbatim. Dictation usually wants clean text.
        if model.supports(.transcriptStyle) {
            options.transcriptStyle = wordForWord ? .verbatim : .clean
        }
        if !words.isEmpty, model.supports(.vocabulary) {
            // Long lists slow the model down and make it guess listed words more often.
            options.vocabulary = Array(words.prefix(100))
        }
        do {
            return try session.run(pcm, options: options).text
        } catch {
            // A list the model rejects must not cost the user the dictation.
            guard !options.vocabulary.isEmpty else { throw error }
            options.vocabulary = []
            return try session.run(pcm, options: options).text
        }
    }
}
