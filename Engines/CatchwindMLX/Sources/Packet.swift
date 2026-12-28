import Darwin
import Foundation

enum PacketError: Error {
    case descriptor, truncated, invalidCount, invalidLanguage, invalidSamples, oversizedReply
}

/// Audio is sent as a little-endian sample count, two ASCII language bytes, then mono Float32 PCM.
struct Request {
    let language: String
    let samples: [Float]

    // Keep this in sync with the two-byte language codes supported by the client.
    // Cantonese uses a three-byte ISO code and is not representable on this wire.
    private static let languages = [
        "zh": "Chinese", "en": "English", "ar": "Arabic", "de": "German",
        "fr": "French", "es": "Spanish", "pt": "Portuguese", "id": "Indonesian",
        "it": "Italian", "ko": "Korean", "ru": "Russian", "th": "Thai",
        "vi": "Vietnamese", "ja": "Japanese", "tr": "Turkish", "hi": "Hindi",
        "ms": "Malay", "nl": "Dutch", "sv": "Swedish", "da": "Danish",
        "fi": "Finnish", "pl": "Polish", "cs": "Czech", "tl": "Filipino",
        "fa": "Persian", "el": "Greek", "ro": "Romanian", "hu": "Hungarian",
        "mk": "Macedonian",
    ]

    static func read(allowing codes: Set<String>) throws -> Request? {
        var header = [UInt8](repeating: 0, count: 4)
        guard try header.withUnsafeMutableBytes({ try fill($0, eofAllowed: true) }) else { return nil }
        let count = Int(UInt32(littleEndian: header.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }))
        guard (1...480_000).contains(count) else { throw PacketError.invalidCount }
        var languageBytes = [UInt8](repeating: 0, count: 2)
        _ = try languageBytes.withUnsafeMutableBytes { try fill($0, eofAllowed: false) }
        guard let code = String(bytes: languageBytes, encoding: .ascii),
              codes.contains(code), let language = languages[code] else { throw PacketError.invalidLanguage }
        // This target is arm64 macOS, so Float memory already has the wire byte order.
        var samples = [Float](repeating: 0, count: count)
        _ = try samples.withUnsafeMutableBytes { try fill($0, eofAllowed: false) }
        guard samples.allSatisfy(\.isFinite) else { throw PacketError.invalidSamples }
        return Request(language: language, samples: samples)
    }

    private static func fill(_ buffer: UnsafeMutableRawBufferPointer, eofAllowed: Bool) throws -> Bool {
        guard let base = buffer.baseAddress else { throw PacketError.descriptor }
        var offset = 0
        while offset < buffer.count {
            let n = Darwin.read(STDIN_FILENO, base.advanced(by: offset), buffer.count - offset)
            if n < 0 && errno == EINTR { continue }
            if n == 0 && eofAllowed && offset == 0 { return false }
            guard n > 0 else { throw PacketError.truncated }
            offset += n
        }
        return true
    }
}

struct Replies {
    private let output: FileHandle

    /// Reserve the original stdout for replies before any model or tokenizer work.
    init() throws {
        let fd = fcntl(STDOUT_FILENO, F_DUPFD_CLOEXEC, 3)
        guard fd >= 0 else { throw PacketError.descriptor }
        output = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        let sink = open("/dev/null", O_WRONLY | O_CLOEXEC)
        guard sink >= 0 else { throw PacketError.descriptor }
        defer { close(sink) }
        guard dup2(sink, STDOUT_FILENO) >= 0, dup2(sink, STDERR_FILENO) >= 0 else {
            throw PacketError.descriptor
        }
        signal(SIGPIPE, SIG_IGN)
    }

    func send(_ text: String) throws {
        let bytes = Data(text.utf8)
        guard let length = UInt32(exactly: bytes.count) else { throw PacketError.oversizedReply }
        var size = length.littleEndian
        var packet = withUnsafeBytes(of: &size) { Data($0) }
        packet.append(bytes)
        try output.write(contentsOf: packet)
    }
}
