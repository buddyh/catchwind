import Foundation

/// One saved transcript.
public struct TranscriptEntry: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let date: Date
    public let text: String
    /// Length of the recorded audio.
    public let audioSeconds: Double
    /// Display name of the model that transcribed it, when known.
    public let modelName: String?
    /// How long the transcription took.
    public let milliseconds: Double

    public init(id: UUID = UUID(), date: Date = Date(), text: String,
                audioSeconds: Double, modelName: String?, milliseconds: Double) {
        self.id = id
        self.date = date
        self.text = text
        self.audioSeconds = audioSeconds
        self.modelName = modelName
        self.milliseconds = milliseconds
    }
}

/// A short list of recent transcripts, newest first. Only the newest
/// `limit` entries are kept.
public struct TranscriptHistory: Equatable, Sendable {
    public static let defaultLimit = 100

    public let limit: Int
    /// Newest first.
    public private(set) var entries: [TranscriptEntry]

    public init(entries: [TranscriptEntry] = [], limit: Int = TranscriptHistory.defaultLimit) {
        self.limit = max(1, limit)
        self.entries = Array(entries.prefix(self.limit))
    }

    public var isEmpty: Bool { entries.isEmpty }
    public var newest: TranscriptEntry? { entries.first }

    public func entry(id: UUID) -> TranscriptEntry? {
        entries.first { $0.id == id }
    }

    /// Adds the entry as the newest and drops the oldest past the limit.
    /// Blank text is ignored. Returns false when nothing was added.
    @discardableResult
    public mutating func append(_ entry: TranscriptEntry) -> Bool {
        guard !entry.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        entries.insert(entry, at: 0)
        if entries.count > limit { entries.removeLast(entries.count - limit) }
        return true
    }

    /// Returns false when no entry has the ID.
    @discardableResult
    public mutating func delete(id: UUID) -> Bool {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return false }
        entries.remove(at: index)
        return true
    }

    public mutating func clear() {
        entries.removeAll()
    }
}

/// Reads and writes a `TranscriptHistory` as JSON.
///
/// Writes are atomic and the file is readable only by the user (0600).
/// A missing file loads as an empty history. A file that can't be read is
/// moved aside, so a bad file never blocks new entries or gets overwritten
/// unseen, and the history starts empty.
public struct TranscriptHistoryFile: Sendable {
    public let url: URL
    public let limit: Int

    public init(url: URL, limit: Int = TranscriptHistory.defaultLimit) {
        self.url = url
        self.limit = limit
    }

    /// What the file holds. The version lets a later build change the shape.
    private struct Envelope: Codable {
        var version: Int
        var entries: [TranscriptEntry]
    }

    private static let currentVersion = 1

    public func load() -> TranscriptHistory {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            return TranscriptHistory(limit: limit) // missing or unreadable: start empty
        }
        do {
            let envelope = try Self.decoder.decode(Envelope.self, from: data)
            return TranscriptHistory(entries: envelope.entries, limit: limit)
        } catch {
            moveAside()
            return TranscriptHistory(limit: limit)
        }
    }

    public func save(_ history: TranscriptHistory) throws {
        let directory = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = try Self.encoder.encode(Envelope(version: Self.currentVersion, entries: history.entries))
        try Self.writeAtomically(data, to: url)
    }

    /// Deletes the file, any copies set aside as unreadable, and temporary
    /// files left by a write that was interrupted. Tries every file, then
    /// throws the first error, so one failure never hides the others.
    public func remove() throws {
        let fm = FileManager.default
        var firstError: Error?
        // List the folder with errors on: a folder that can't be read must not
        // pass as "nothing left to delete".
        let directory = url.deletingLastPathComponent()
        var names: [String] = []
        if fm.fileExists(atPath: directory.path) {
            names = try fm.contentsOfDirectory(atPath: directory.path)
        }
        let extras = names.filter { isSetAside($0) || isLeftoverTemp($0) }.map { directory.appendingPathComponent($0) }
        for file in [url] + extras where fm.fileExists(atPath: file.path) {
            do { try fm.removeItem(at: file) } catch { firstError = firstError ?? error }
        }
        if let firstError { throw firstError }
    }

    private func isSetAside(_ name: String) -> Bool { name.hasPrefix(asidePrefix) }

    private func isLeftoverTemp(_ name: String) -> Bool {
        name.hasPrefix("." + url.lastPathComponent + ".") && name.hasSuffix(".tmp")
    }

    /// Temporary files from `writeAtomically` that a crash left behind.
    public func leftoverTempFiles() -> [URL] {
        let directory = url.deletingLastPathComponent()
        let prefix = "." + url.lastPathComponent + "."
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return names.filter { $0.hasPrefix(prefix) && $0.hasSuffix(".tmp") }.sorted()
            .map { directory.appendingPathComponent($0) }
    }

    /// Files moved aside by `load()` because they couldn't be read.
    public func setAsideFiles() -> [URL] {
        let directory = url.deletingLastPathComponent()
        let prefix = asidePrefix
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return names.filter { $0.hasPrefix(prefix) }.sorted().map { directory.appendingPathComponent($0) }
    }

    // MARK: Private

    private var asidePrefix: String {
        url.deletingPathExtension().lastPathComponent + ".unreadable-"
    }

    private func moveAside() {
        let stamp = Self.stampFormatter.string(from: Date())
        let ext = url.pathExtension.isEmpty ? "" : "." + url.pathExtension
        var target = url.deletingLastPathComponent().appendingPathComponent(asidePrefix + stamp + ext)
        var n = 2
        while FileManager.default.fileExists(atPath: target.path) {
            target = url.deletingLastPathComponent().appendingPathComponent("\(asidePrefix)\(stamp)-\(n)\(ext)")
            n += 1
        }
        try? FileManager.default.moveItem(at: url, to: target)
    }

    /// Writes to a 0600 temporary file beside the target, then renames it into
    /// place, so readers see the old file or the new one, never part of one,
    /// and the text is never readable by other users, even briefly.
    private static func writeAtomically(_ data: Data, to url: URL) throws {
        let temp = url.deletingLastPathComponent()
            .appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString).tmp")
        let fd = open(temp.path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
        guard fd >= 0 else { throw posixError() }
        var renamed = false
        defer { if !renamed { unlink(temp.path) } }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        try handle.write(contentsOf: data)
        try handle.synchronize()
        try handle.close()
        // The renamed file keeps the temp file's 0600 mode.
        guard rename(temp.path, url.path) == 0 else { throw posixError() }
        renamed = true
    }

    private static func posixError() -> Error {
        POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }

    private static var encoder: JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .secondsSince1970
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }

    private static var decoder: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .secondsSince1970
        return d
    }

    private static var stampFormatter: DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmmss"
        return f
    }
}
