import Foundation

/// Reads and edits the vocabulary file. The user, the app and other programs may
/// all change it, so every edit starts from what is on disk.
public struct VocabularyFile: Sendable {
    public static let maxBytes = 1_000_000

    public let url: URL

    public init(url: URL) { self.url = url }

    public enum FileError: Error, Equatable, LocalizedError {
        case tooLarge, notText, notWritable, busy
        public var errorDescription: String? {
            switch self {
            case .tooLarge: "The vocabulary file is over 1 MB."
            case .notText: "The vocabulary file is not UTF-8 text."
            case .notWritable: "The vocabulary file is read-only."
            case .busy: "Another program is changing the vocabulary. Try again."
            }
        }
    }

    /// A missing file is an empty vocabulary. Other failures throw, so an edit
    /// never replaces a file that couldn't be read.
    public func text() throws -> String {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch CocoaError.fileReadNoSuchFile {
            return ""
        }
        guard data.count <= Self.maxBytes else { throw FileError.tooLarge }
        guard let text = String(data: data, encoding: .utf8) else { throw FileError.notText }
        return text
    }

    public func add(_ word: String, heard: [String]) throws {
        try locked {
            let current = try text()
            try write(try Vocabulary.adding(word, heard: heard, to: current.isEmpty ? Self.header : current))
        }
    }

    /// Returns false when the word has no line.
    @discardableResult
    public func remove(_ word: String) throws -> Bool {
        try locked {
            guard let text = Vocabulary.removing(word, from: try text()) else { return false }
            try write(text)
            return true
        }
    }

    /// Make the file with its instructions, if there is none yet.
    public func createIfMissing() throws {
        try locked {
            if !FileManager.default.fileExists(atPath: url.path) { try write(Self.header) }
        }
    }

    /// The file itself. Links are followed, also to a file that doesn't exist yet,
    /// so a file kept in a dotfiles folder isn't replaced by a copy.
    var target: URL {
        var target = url
        for _ in 0..<16 {
            guard let link = try? FileManager.default.destinationOfSymbolicLink(atPath: target.path) else { break }
            target = URL(fileURLWithPath: link, relativeTo: target.deletingLastPathComponent()).absoluteURL
        }
        return target
    }

    /// Run a whole edit alone. Agents run commands in parallel, and without this
    /// the last one to write would drop the words of the others. The lock is a
    /// separate file, because each write replaces the vocabulary file.
    private func locked<T>(_ edit: () throws -> T) throws -> T {
        let folder = target.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let fd = open(folder.appendingPathComponent(".\(target.lastPathComponent).lock").path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw FileError.notWritable }
        defer { close(fd) } // also unlocks
        // An edit takes milliseconds. Give up rather than block the app.
        let deadline = ContinuousClock.now + .seconds(2)
        while flock(fd, LOCK_EX | LOCK_NB) != 0 {
            guard ContinuousClock.now < deadline else { throw FileError.busy }
            usleep(5_000)
        }
        return try edit()
    }

    private func write(_ text: String) throws {
        let target = target
        if FileManager.default.fileExists(atPath: target.path), !FileManager.default.isWritableFile(atPath: target.path) {
            throw FileError.notWritable // an atomic write would replace it anyway
        }
        let mode = (try? FileManager.default.attributesOfItem(atPath: target.path))?[.posixPermissions] ?? 0o600
        try Data(text.utf8).write(to: target, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: target.path)
    }

    static let header = """
    # Catchwind vocabulary. One word per line: the correct spelling, a colon, then
    # what the app writes instead, separated by commas. Changes apply to the next
    # dictation. A word on its own line only gets its capitals corrected.
    #
    # QuickTime: quick time, quicktyme


    """
}

/// Keeps the parsed vocabulary and reads the file again when it changes.
public final class VocabularyCache {
    public let file: VocabularyFile
    private var vocabulary = Vocabulary()
    private var stamp: Stamp?
    /// Why the file can't be used now. The last good vocabulary stays in use.
    public private(set) var failure: String?

    private struct Stamp: Equatable {
        var modified: Date?, size: Int?, inode: Int?
    }

    public init(file: VocabularyFile) { self.file = file }

    public func current() -> Vocabulary {
        let attributes = try? FileManager.default.attributesOfItem(atPath: file.target.path)
        let now = Stamp(modified: attributes?[.modificationDate] as? Date, size: attributes?[.size] as? Int,
                        inode: attributes?[.systemFileNumber] as? Int)
        guard now != stamp else { return vocabulary }
        do {
            vocabulary = Vocabulary(parsing: try file.text())
            failure = nil
            stamp = now
        } catch {
            failure = error.localizedDescription
            stamp = nil // try again next time
        }
        return vocabulary
    }
}
