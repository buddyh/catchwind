import Foundation

/// Fermion's ABI 1. Use the package's own windowing for short and long recordings.
/// On older systems even loading this library would require newer Core ML APIs.
final class PhononRecognizer: LocalRecognizer {
    enum Failure: LocalizedError {
        case system, load, decode
        var errorDescription: String? {
            switch self {
            case .system: "Phonon needs Apple silicon and macOS 15 or later. Choose another model."
            case .load: "Core ML couldn't prepare Phonon. Check free space on your Mac and try again."
            case .decode: "Phonon couldn't transcribe this recording."
            }
        }
    }

    private typealias Version = @convention(c) () -> Int32
    private typealias Handle = UnsafeMutableRawPointer
    private typealias CString = UnsafeMutablePointer<CChar>
    private typealias Open = @convention(c) (UnsafePointer<CChar>, Int32, Int32, CString?, Int32) -> Handle?
    private typealias Close = @convention(c) (Handle) -> Void
    private typealias Release = @convention(c) (CString) -> Void
    private typealias Progress = @convention(c) (Int32, Int32, Handle?) -> Void
    private typealias Recognize = @convention(c) (
        Handle, UnsafePointer<CChar>?, UnsafePointer<Float>, Int64, Int32, Double, Double,
        Progress?, Handle?, UnsafePointer<Int32>?, CString?, Int32
    ) -> CString?

    private struct Transcript: Decodable { let text: String }

    // The runtime can still be loading smaller encoder windows after the first call.
    // Keep its code resident across switches, while closing each model independently.
    private static let library = Result { try NativeSpeechLibrary("libphonon_coreml.dylib") }
    private let handle: Handle
    private let close: Close
    private let release: Release
    private let recognize: Recognize
    let languages: [String]
    let maxAudioMs: Int64 = 0

    init(path: String) throws {
        guard #available(macOS 15, *) else { throw Failure.system }
        // Phonon infers language from the audio. The verified catalog records
        // the languages supported by this exact English or multilingual export.
        let name = URL(fileURLWithPath: path).lastPathComponent
        languages = ModelLocator.loadCatalog()?.models.first { $0.file == name && $0.backend == .phonon }?.languages ?? ["en"]
        let library = try Self.library.get()
        let version = try library.symbol("pcm_abi_version", as: Version.self)
        guard version() == 1 else { throw NativeSpeechLibrary.Failure.unavailable }
        let open = try library.symbol("pcm_open", as: Open.self)
        close = try library.symbol("pcm_close", as: Close.self)
        release = try library.symbol("pcm_free", as: Release.self)
        recognize = try library.symbol("pcm_transcribe_long", as: Recognize.self)
        guard let handle = path.withCString({ open($0, 2, 0, nil, 0) }) else { throw Failure.load }
        self.handle = handle
    }

    deinit { close(handle) }

    func transcribe(_ pcm: [Float], language: String, words: [String], wordForWord: Bool) throws -> String {
        guard !pcm.isEmpty else { return "" }
        return try pcm.withUnsafeBufferPointer { samples in
            guard let base = samples.baseAddress,
                  let result = recognize(handle, nil, base, Int64(samples.count), 1, 15, 10,
                                         nil, nil, nil, nil, 0) else { throw Failure.decode }
            defer { release(result) }
            let data = Data(bytes: result, count: strlen(result))
            guard let transcript = try? JSONDecoder().decode(Transcript.self, from: data) else {
                throw Failure.decode
            }
            return transcript.text
        }
    }
}
