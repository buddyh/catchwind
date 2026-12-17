import Foundation

/// The sentences the user reads aloud. The text is the reference the
/// transcripts are scored against, so it avoids numbers and contractions,
/// which models may write in more than one correct way. It does include
/// names and product words, the part of real dictation that models get wrong.
public enum VoicePrompts {
    public static let sentences: [String] = [
        "Please send the quarterly report to the whole team before Thursday afternoon.",
        "Can you check whether the build passed on GitHub, and if it did, merge the branch into main?",
        "The Postgres migration failed again, so roll back the schema and page whoever is on call.",
        "Remind me to ask Priya about the Kubernetes cluster and the missing invoice from Datadog.",
        "I think we should push the launch back a week so the documentation has time to catch up.",
        "Honestly, the espresso at that little cafe on Fremont Street beats anything downtown.",
    ]
}

/// One recording of one prompt.
public struct VoiceSample: Codable, Equatable, Sendable {
    /// Index into `VoicePrompts.sentences` at the time of recording.
    public let prompt: Int
    /// The sentence that was read. Stored, so a later change to the prompts
    /// can't score an old recording against new text.
    public let text: String
    /// File name inside the store's directory.
    public let file: String
    public let seconds: Double
    public let recorded: Date

    public init(prompt: Int, text: String, file: String, seconds: Double, recorded: Date) {
        self.prompt = prompt
        self.text = text
        self.file = file
        self.seconds = seconds
        self.recorded = recorded
    }
}

/// The user's voice recordings, kept in one private folder: the folder is
/// 0700, every file in it is 0600. Recordings are 16 kHz mono 16-bit WAV.
/// Nothing here uploads anything.
public struct VoiceSampleStore: Sendable {
    public enum StoreError: Error, LocalizedError, Equatable {
        case tooShort
        case badPrompt
        case unreadable(String)

        public var errorDescription: String? {
            switch self {
            case .tooShort: "That recording was too short. Read the whole sentence."
            case .badPrompt: "There is no such sentence."
            case .unreadable(let file): "The recording \(file) could not be read."
            }
        }
    }

    public static let sampleRate = 16_000
    /// Shorter recordings are treated as a mistake.
    public static let minimumSeconds = 1.0

    public let directory: URL
    private var indexURL: URL { directory.appendingPathComponent("samples.json") }

    public init(directory: URL) {
        self.directory = directory
    }

    /// Recorded samples, in prompt order. Entries whose file is missing are left out.
    public func samples() -> [VoiceSample] {
        guard let data = try? Data(contentsOf: indexURL),
              let list = try? Self.decoder.decode([VoiceSample].self, from: data) else { return [] }
        return list
            .filter { FileManager.default.fileExists(atPath: url(for: $0).path) }
            .sorted { $0.prompt < $1.prompt }
    }

    public func url(for sample: VoiceSample) -> URL {
        directory.appendingPathComponent(sample.file)
    }

    /// Save a recording of one prompt, replacing an earlier one of the same prompt.
    @discardableResult
    public func save(prompt: Int, pcm: [Float], now: Date = Date()) throws -> VoiceSample {
        guard VoicePrompts.sentences.indices.contains(prompt) else { throw StoreError.badPrompt }
        let seconds = Double(pcm.count) / Double(Self.sampleRate)
        guard seconds >= Self.minimumSeconds else { throw StoreError.tooShort }
        try prepareDirectory()
        let sample = VoiceSample(prompt: prompt, text: VoicePrompts.sentences[prompt],
                                 file: "sentence-\(prompt + 1).wav", seconds: seconds,
                                 // Whole seconds, the precision the index keeps.
                                 recorded: Date(timeIntervalSince1970: now.timeIntervalSince1970.rounded(.down)))
        try writePrivate(WAV.encode(pcm, sampleRate: Self.sampleRate), to: url(for: sample))
        var list = samples().filter { $0.prompt != prompt }
        list.append(sample)
        list.sort { $0.prompt < $1.prompt }
        try writePrivate(Self.encoder.encode(list), to: indexURL)
        return sample
    }

    public func load(_ sample: VoiceSample) throws -> [Float] {
        guard let data = try? Data(contentsOf: url(for: sample)), let pcm = WAV.decode(data) else {
            throw StoreError.unreadable(sample.file)
        }
        return pcm
    }

    /// True when the folder exists, even if its index is missing or damaged.
    public var hasFiles: Bool { FileManager.default.fileExists(atPath: directory.path) }

    /// Remove every recording and the folder itself.
    public func deleteAll() throws {
        guard FileManager.default.fileExists(atPath: directory.path) else { return }
        try FileManager.default.removeItem(at: directory)
    }

    private func prepareDirectory() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
    }

    private func writePrivate(_ data: Data, to url: URL) throws {
        try data.write(to: url, options: [.atomic])
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    private static var encoder: JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }

    private static var decoder: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }
}

/// Minimal mono 16-bit PCM WAV, enough for the files this app writes.
public enum WAV {
    public static func encode(_ pcm: [Float], sampleRate: Int) -> Data {
        var data = Data()
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
        let bytes = UInt32(pcm.count * 2)
        data.append(contentsOf: Array("RIFF".utf8)); u32(36 + bytes)
        data.append(contentsOf: Array("WAVE".utf8))
        data.append(contentsOf: Array("fmt ".utf8)); u32(16)
        u16(1); u16(1); u32(UInt32(sampleRate)); u32(UInt32(sampleRate * 2)); u16(2); u16(16)
        data.append(contentsOf: Array("data".utf8)); u32(bytes)
        for sample in pcm {
            let clipped = max(-1, min(1, sample.isFinite ? sample : 0))
            u16(UInt16(bitPattern: Int16((clipped * 32767).rounded())))
        }
        return data
    }

    /// Decodes mono 16-bit PCM. Returns nil for anything else.
    public static func decode(_ data: Data) -> [Float]? {
        let bytes = [UInt8](data)
        guard bytes.count >= 12, String(decoding: bytes[0..<4], as: UTF8.self) == "RIFF",
              String(decoding: bytes[8..<12], as: UTF8.self) == "WAVE" else { return nil }
        func u32(_ i: Int) -> Int { Int(bytes[i]) | Int(bytes[i + 1]) << 8 | Int(bytes[i + 2]) << 16 | Int(bytes[i + 3]) << 24 }
        func u16(_ i: Int) -> Int { Int(bytes[i]) | Int(bytes[i + 1]) << 8 }
        var offset = 12
        var formatOK = false
        while offset + 8 <= bytes.count {
            let id = String(decoding: bytes[offset..<offset + 4], as: UTF8.self)
            let size = u32(offset + 4)
            let body = offset + 8
            if id == "fmt " {
                guard body + 16 <= bytes.count else { return nil }
                formatOK = u16(body) == 1 && u16(body + 2) == 1 && u16(body + 14) == 16
            } else if id == "data" {
                guard formatOK else { return nil }
                let end = min(bytes.count, body + size)
                var out: [Float] = []
                out.reserveCapacity((end - body) / 2)
                var i = body
                while i + 1 < end {
                    out.append(Float(Int16(bitPattern: UInt16(u16(i)))) / 32767)
                    i += 2
                }
                return out
            }
            offset = body + size + (size & 1)
        }
        return nil
    }
}
