import CSherpa
import DictationCore
import Foundation
import TranscribeCpp

/// The engine queue owns the recognizer and creates one stream per utterance.
final class SherpaRecognizer: LocalRecognizer {
    let languages: [String]
    let maxAudioMs: Int64 = 30_000

    // Rumble's tokenizer expects the literal English language name, independent
    // of the Mac's locale. Limit the picker to the checkpoint's support_languages.
    static let rumbleLanguages = [
        ("en", "English"), ("zh", "Chinese"), ("yue", "Cantonese"), ("ar", "Arabic"),
        ("de", "German"), ("fr", "French"), ("es", "Spanish"), ("pt", "Portuguese"),
        ("id", "Indonesian"), ("it", "Italian"), ("ko", "Korean"), ("ru", "Russian"),
        ("th", "Thai"), ("vi", "Vietnamese"), ("ja", "Japanese"), ("tr", "Turkish"),
        ("hi", "Hindi"), ("ms", "Malay"), ("nl", "Dutch"), ("sv", "Swedish"),
        ("da", "Danish"), ("fi", "Finnish"), ("pl", "Polish"), ("cs", "Czech"),
        ("fil", "Filipino"), ("fa", "Persian"), ("el", "Greek"), ("ro", "Romanian"),
        ("hu", "Hungarian"), ("mk", "Macedonian"),
    ]

    private enum Failure: LocalizedError {
        case incomplete, load, decode, tooLong

        var errorDescription: String? {
            switch self {
            case .incomplete: "This download is missing model files or contains unexpected files. Download it again."
            case .load: "This speech model couldn’t load. Download it again or try another model."
            case .decode: "This model couldn’t transcribe the audio. Try another model."
            case .tooLong: "This model needs audio in sections of 30 seconds or less."
            }
        }
    }

    private let runtime: NativeSpeechLibrary
    private let library: NativeSpeechLibrary
    private let layout: Layout
    private let recognizer: OpaquePointer
    private let destroyRecognizer: CWDestroyRecognizer
    private let createStream: CWCreateStream
    private let destroyStream: CWDestroyStream
    private let setOption: CWSetStreamOption
    private let accept: CWAcceptWaveform
    private let decode: CWDecodeStream
    private let getResult: CWGetResult
    private let destroyResult: CWDestroyResult

    /// ModelStore authenticates the assets. Pick the C API by the exact verified
    /// layout, never by a display name or an arbitrary ONNX file.
    enum Layout {
        case speedASR, transducer, rumble

        /// Only SpeedASR uses VoiceA markers. Other models can dictate literal angle brackets.
        func transcript(_ raw: String) -> String {
            self == .speedASR ? SherpaRecognizer.normalize(raw) : raw.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        /// At the limit Sherpa returns a successful prefix without confirming
        /// the end token. Discard it so the engine can retry shorter sections.
        func validateTokenCount(_ count: Int32) throws {
            guard self == .rumble, count >= CWRumbleMaxNewTokens else { return }
            throw TranscribeError.outputTruncated(message: "Rumble reached its output limit.", partial: nil)
        }

        init(at root: URL) throws {
            func contents(_ directory: URL) throws -> Set<String> {
                guard let files = try? ModelStore.packageContents(at: directory) else { throw Failure.incomplete }
                return files
            }
            let files = try contents(root)
            if files == ["encoder-epoch-99-avg-1.onnx", "decoder-epoch-99-avg-1.onnx",
                         "joiner-epoch-99-avg-1.onnx", "tokens.txt"] {
                self = .speedASR
            } else if files == ["encoder.onnx", "decoder.onnx", "joiner.onnx", "tokens.txt"] {
                self = .transducer
            } else if files == ["conv_frontend.onnx", "encoder.int8.onnx", "decoder.int8.onnx", "tokenizer"],
                      try contents(root.appendingPathComponent("tokenizer")) ==
                        ["merges.txt", "tokenizer_config.json", "vocab.json"] {
                self = .rumble
            } else {
                throw Failure.incomplete
            }
        }
    }

    init(path: String) throws {
        let root = URL(fileURLWithPath: path, isDirectory: true)
        layout = try Layout(at: root)
        languages = layout == .rumble ? Self.rumbleLanguages.map(\.0) : ["en"]
        func checked(_ name: String) throws -> String {
            let file = root.appendingPathComponent(name).path
            guard let attributes = try? FileManager.default.attributesOfItem(atPath: file),
                  attributes[.type] as? FileAttributeType == .typeRegular,
                  let size = attributes[.size] as? NSNumber, size.int64Value > 0,
                  FileManager.default.isReadableFile(atPath: file) else { throw Failure.incomplete }
            return file
        }

        runtime = try NativeSpeechLibrary("libonnxruntime.dylib")
        library = try NativeSpeechLibrary("libsherpa-onnx-c-api.dylib")
        let create = try library.symbol("SherpaOnnxCreateOfflineRecognizer", as: CWCreateRecognizer.self)
        destroyRecognizer = try library.symbol("SherpaOnnxDestroyOfflineRecognizer", as: CWDestroyRecognizer.self)
        createStream = try library.symbol("SherpaOnnxCreateOfflineStream", as: CWCreateStream.self)
        destroyStream = try library.symbol("SherpaOnnxDestroyOfflineStream", as: CWDestroyStream.self)
        setOption = try library.symbol("SherpaOnnxOfflineStreamSetOption", as: CWSetStreamOption.self)
        accept = try library.symbol("SherpaOnnxAcceptWaveformOffline", as: CWAcceptWaveform.self)
        decode = try library.symbol("SherpaOnnxDecodeOfflineStream", as: CWDecodeStream.self)
        getResult = try library.symbol("SherpaOnnxGetOfflineStreamResult", as: CWGetResult.self)
        destroyResult = try library.symbol("SherpaOnnxDestroyOfflineRecognizerResult", as: CWDestroyResult.self)
        let handle: OpaquePointer?
        switch layout {
        case .speedASR, .transducer:
            // Reviewed English offline transducers share the 16 kHz, 80-bin feature configuration.
            let suffix = layout == .speedASR ? "-epoch-99-avg-1.onnx" : ".onnx"
            handle = try CWCreateOfflineTransducer(create, checked("encoder" + suffix), checked("decoder" + suffix),
                                                   checked("joiner" + suffix), checked("tokens.txt"))
        case .rumble:
            for name in ["merges.txt", "tokenizer_config.json", "vocab.json"] {
                _ = try checked("tokenizer/" + name)
            }
            handle = try CWCreateRumble(create, checked("conv_frontend.onnx"), checked("encoder.int8.onnx"),
                                        checked("decoder.int8.onnx"), root.appendingPathComponent("tokenizer").path)
        }
        guard let handle else { throw Failure.load }
        recognizer = handle
    }

    deinit { destroyRecognizer(recognizer) }

    func transcribe(_ pcm: [Float], language: String, words: [String], wordForWord: Bool) throws -> String {
        guard pcm.count <= Int(maxAudioMs) * 16 else { throw Failure.tooLong }
        let samples = try Self.prepare(pcm)
        guard !samples.isEmpty else { return "" }
        guard let stream = createStream(recognizer) else { throw Failure.decode }
        defer { destroyStream(stream) }
        if layout == .rumble {
            // With auto-detection Sherpa strips the generated language prefix
            // from the token count, hiding an exhausted output budget.
            let name = Self.rumbleLanguages.first { $0.0 == language }?.1 ?? "English"
            setOption(stream, "language", name)
        }
        samples.withUnsafeBufferPointer { accept(stream, 16_000, $0.baseAddress, Int32($0.count)) }
        decode(recognizer, stream)
        guard let result = getResult(stream) else { throw Failure.decode }
        defer { destroyResult(result) }
        try layout.validateTokenCount(result.pointee.count)
        guard let text = result.pointee.text, let raw = String(validatingCString: text) else { throw Failure.decode }
        return layout.transcript(raw)
    }

    /// Silent windows can decode as “Yeah”. Ignore digital silence before
    /// padding a short utterance to the checkpoint's one-second minimum.
    static func prepare(_ pcm: [Float]) throws -> [Float] {
        guard pcm.allSatisfy(\.isFinite) else { throw Failure.decode }
        guard pcm.contains(where: { abs($0) >= 1.0 / 32_768 }) else { return [] }
        return pcm.count < 16_000 ? pcm + Array(repeating: 0, count: 16_000 - pcm.count) : pcm
    }

    /// Sherpa can attach VoiceA markers to a preceding word or return them
    /// separately. Capitalization applies to that word, never to the next one.
    static func normalize(_ text: String) -> String {
        let separated = text.replacingOccurrences(of: "<[^>]+>", with: " $0 ", options: .regularExpression)
        var words: [String] = []
        for token in separated.split(whereSeparator: \.isWhitespace) {
            switch token {
            case "<cap>", "<upp>":
                guard let word = words.popLast() else { continue }
                words.append(token == "<upp>" ? word.uppercased() : word.prefix(1).uppercased() + word.dropFirst())
            case "<.>", "<,>", "<?>", "<!>":
                guard !words.isEmpty else { continue }
                words[words.count - 1] += token.dropFirst().dropLast()
            default:
                if !token.hasPrefix("<") { words.append(String(token)) }
            }
        }
        return words.joined(separator: " ")
    }
}
