import Foundation

/// Reads and edits the vocabulary file. The user, the app and other programs may
/// all change it, so every edit starts from what is on disk.
public struct VocabularyFile: Sendable {
    public static let maxBytes = 1_000_000

    public let url: URL

    public init(url: URL) { self.url = url }

    public enum FileError: Error, Equatable, LocalizedError {
        case tooLarge, notText
        public var errorDescription: String? {
            switch self {
            case .tooLarge: "The vocabulary file is over 1 MB."
            case .notText: "The vocabulary file is not UTF-8 text."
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
        let current = try text()
        try write(try Vocabulary.adding(word, heard: heard, to: current.isEmpty ? Self.header : current))
    }

    /// Returns false when the word has no line.
    @discardableResult
    public func remove(_ word: String) throws -> Bool {
        guard let text = Vocabulary.removing(word, from: try text()) else { return false }
        try write(text)
        return true
    }

    /// Make the file with its instructions, if there is none yet.
    public func createIfMissing() throws {
        if !FileManager.default.fileExists(atPath: url.path) { try write(Self.header) }
    }

    private func write(_ text: String) throws {
        // Follow a link, so a file kept in a dotfiles folder isn't replaced by a copy.
        let target = url.resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        let mode = (try? FileManager.default.attributesOfItem(atPath: target.path))?[.posixPermissions] ?? 0o600
        try Data(text.utf8).write(to: target, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: target.path)
    }

    static let header = """
    # Catchwind vocabulary. One word per line: the correct spelling, a colon, then
    # what the app writes instead, separated by commas. Changes apply to the next
    # dictation. A word on its own line only gets its capitals corrected.
    #
    # LiveTab: live tab, lifetab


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
        let attributes = try? FileManager.default.attributesOfItem(atPath: file.url.resolvingSymlinksInPath().path)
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
