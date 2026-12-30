import Darwin
import DictationCore
import Foundation

/// Run the MLX GPU stack only while a Qwen model is selected. Audio and
/// transcripts stay on anonymous pipes. No server, temporary file or network.
final class MLXRecognizer: LocalRecognizer {
    static let supportedLanguages = "en zh ar de fr es pt id it ko ru th vi ja tr hi ms nl sv da fi pl cs fil fa el ro hu mk"
        .split(separator: " ").map(String.init)
    let languages: [String]
    let maxAudioMs: Int64 = 30_000
    private let arguments: [String]
    private var worker: MLXWorker?

    init(path: String) throws {
        let name = URL(fileURLWithPath: path).lastPathComponent
        let file = ModelLocator.loadCatalog()?.models.first { $0.backend == .mlx && $0.file == name }
        languages = Self.languages(for: file)
        arguments = try Self.helperArguments(path: path, file: file, bundled: ModelLocator.loadBundledCatalog())
        worker = try MLXWorker(arguments: arguments)
    }

    /// Bundled checkpoints retain compiled pins. For a new package, pass the app's
    /// authenticated catalog entry directly. Nothing inside the folder authorizes it.
    static func helperArguments(path: String, file: CatalogModel?, bundled: RuntimeCatalog?) throws -> [String] {
        let name = URL(fileURLWithPath: path).lastPathComponent
        guard let bundled else { throw MLXWorker.Failure.unavailable }
        if bundled.models.contains(where: { $0.file == name }) { return [path] }
        guard let file, file.backend == .mlx, file.file == name else { throw MLXWorker.Failure.unavailable }
        return [path, try JSONEncoder().encode(file).base64EncodedString()]
    }

    static func languages(for file: CatalogModel?) -> [String] {
        let allowed = file?.languages.filter { supportedLanguages.contains($0) } ?? []
        return allowed.isEmpty ? ["en"] : allowed
    }

    func transcribe(_ pcm: [Float], language: String, words: [String], wordForWord: Bool) throws -> String {
        guard !pcm.isEmpty else { return "" }
        guard pcm.count <= 480_000, pcm.allSatisfy(\.isFinite), languages.contains(language) else {
            throw MLXWorker.Failure.invalidInput
        }
        // A failed request must never leave stale bytes for the next dictation.
        do {
            let live = try worker ?? MLXWorker(arguments: arguments)
            worker = live
            return try live.recognize(pcm, language: language == "fil" ? "tl" : language)
        } catch {
            worker = nil
            throw error
        }
    }
}

/// One request at a time on the recognition queue. Limit reads and writes so a
/// hung helper cannot block a switch or retain a recording indefinitely.
final class MLXWorker {
    enum Failure: LocalizedError {
        case invalidInput, unavailable, timeout, connection
        var errorDescription: String? {
            switch self {
            case .invalidInput: "Check the language and try recording again."
            case .unavailable: "Couldn’t prepare the MLX model. Check its files or choose another model."
            case .timeout: "The MLX model took too long. Try again or choose a smaller model."
            case .connection: "The MLX engine stopped. Try again to reload it."
            }
        }
    }

    private let process = Process()
    private let input = Pipe()
    private let output = Pipe()

    init(arguments: [String]) throws {
        guard let url = SpeechBackend.mlxHelper else { throw NativeSpeechLibrary.Failure.unavailable }
        process.executableURL = url
        process.arguments = arguments
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        let writeFD = input.fileHandleForWriting.fileDescriptor
        let readFD = output.fileHandleForReading.fileDescriptor
        guard fcntl(writeFD, F_SETNOSIGPIPE, 1) == 0,
              fcntl(writeFD, F_SETFL, O_NONBLOCK) == 0, fcntl(readFD, F_SETFL, O_NONBLOCK) == 0 else {
            throw Failure.unavailable
        }
        do {
            try process.run()
            guard try Self.receive(fd: readFD, until: .now() + 90) == "READY" else { throw Failure.unavailable }
        } catch Failure.timeout {
            throw Failure.timeout
        } catch {
            throw Failure.unavailable
        }
    }

    deinit {
        try? input.fileHandleForWriting.close()
        try? output.fileHandleForReading.close()
        // EOF is the normal shutdown. Give the worker time to release Metal
        // buffers without making the main thread wait for process termination.
        if process.isRunning {
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 2) { [process] in
                if process.isRunning { process.terminate() }
            }
        }
    }

    func recognize(_ audio: [Float], language: String) throws -> String {
        let deadline = DispatchTime.now() + 60
        let fd = input.fileHandleForWriting.fileDescriptor
        var count = UInt32(audio.count).littleEndian
        var header = withUnsafeBytes(of: &count) { Data($0) }
        header.append(contentsOf: language.utf8)
        try header.withUnsafeBytes { try Self.write($0, to: fd, until: deadline) }
        try audio.withUnsafeBytes { try Self.write($0, to: fd, until: deadline) }
        return try Self.receive(fd: output.fileHandleForReading.fileDescriptor, until: deadline)
    }

    private static func wait(_ fd: Int32, for events: Int16, until deadline: DispatchTime) throws {
        var descriptor = pollfd(fd: fd, events: events, revents: 0)
        while true {
            let now = DispatchTime.now().uptimeNanoseconds
            guard now < deadline.uptimeNanoseconds else { throw Failure.timeout }
            let ms = (deadline.uptimeNanoseconds - now) / 1_000_000
            let ready = poll(&descriptor, 1, max(1, Int32(clamping: ms)))
            if ready < 0 && errno == EINTR { continue }
            if ready == 0 { throw Failure.timeout }
            guard ready > 0, descriptor.revents & events != 0 else { throw Failure.connection }
            return
        }
    }

    private static func write(_ bytes: UnsafeRawBufferPointer, to fd: Int32, until deadline: DispatchTime) throws {
        guard let base = bytes.baseAddress else { return }
        var offset = 0
        while offset < bytes.count {
            try wait(fd, for: Int16(POLLOUT), until: deadline)
            let n = Darwin.write(fd, base.advanced(by: offset), bytes.count - offset)
            if n < 0 && (errno == EINTR || errno == EAGAIN) { continue }
            guard n > 0 else { throw Failure.connection }
            offset += n
        }
    }

    static func receive(fd: Int32, until deadline: DispatchTime) throws -> String {
        func read(_ length: Int) throws -> Data {
            var data = Data(count: length)
            try data.withUnsafeMutableBytes { buffer in
                guard let base = buffer.baseAddress else { return }
                var offset = 0
                while offset < length {
                    try wait(fd, for: Int16(POLLIN), until: deadline)
                    let n = Darwin.read(fd, base.advanced(by: offset), length - offset)
                    if n < 0 && (errno == EINTR || errno == EAGAIN) { continue }
                    guard n > 0 else { throw Failure.connection }
                    offset += n
                }
            }
            return data
        }
        let count = try read(4).withUnsafeBytes { UInt32(littleEndian: $0.loadUnaligned(as: UInt32.self)) }
        guard count <= 1_048_576,
              let value = String(data: try read(Int(count)), encoding: .utf8) else { throw Failure.connection }
        return value
    }
}
