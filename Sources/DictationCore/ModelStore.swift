import CryptoKit
import Foundation

/// Fetches a URL to a local file. The app uses URLSession; tests use a fake.
public protocol ModelDownloading: Sendable {
    /// Download `url` to `destination`, reporting progress from 0 to 1.
    func download(_ url: URL, to destination: URL, progress: @escaping @Sendable (Double) -> Void) async throws
}

public enum ModelStoreError: Error, Equatable, LocalizedError {
    case checksumMismatch(expected: String, actual: String)
    case sizeMismatch(expected: Int64, actual: Int64)
    case notInstalled(String)
    case nothingToRevert

    public var errorDescription: String? {
        switch self {
        case .checksumMismatch: "The download didn't match its SHA-256. Nothing was installed."
        case .sizeMismatch: "The download was the wrong size. Nothing was installed."
        case let .notInstalled(id): "\(id) is not installed."
        case .nothingToRevert: "There is no previous model to go back to."
        }
    }
}

/// Which model is active, and which one to go back to.
public struct ModelSelection: Codable, Equatable, Sendable {
    public var activeID: String?
    public var previousID: String?
    /// Model IDs whose file passed the SHA-256 check when installed.
    public var verified: [String: String] = [:]

    public init(activeID: String? = nil, previousID: String? = nil) {
        self.activeID = activeID
        self.previousID = previousID
    }
}

/// Stores verified model files in one directory and remembers the active and
/// previous model. A model file only appears under its final name after its
/// size and SHA-256 both match the catalog, so a bad or partial download can
/// never become the active model.
public final class ModelStore: @unchecked Sendable {
    public let directory: URL
    private let downloader: ModelDownloading
    private let lock = NSLock()
    private var stateURL: URL { directory.appendingPathComponent("selection.json") }

    public init(directory: URL, downloader: ModelDownloading) {
        self.directory = directory
        self.downloader = downloader
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    // MARK: Selection

    public var selection: ModelSelection { lock.withLock { readSelection() } }

    /// Must be called with `lock` held.
    private func readSelection() -> ModelSelection {
        guard let data = try? Data(contentsOf: stateURL) else { return ModelSelection() }
        if let s = try? JSONDecoder().decode(ModelSelection.self, from: data) { return s }
        // Keep an unreadable file for inspection instead of silently overwriting it.
        let backup = stateURL.appendingPathExtension("unreadable")
        try? FileManager.default.removeItem(at: backup)
        try? FileManager.default.moveItem(at: stateURL, to: backup)
        return ModelSelection()
    }

    /// Read, change and write the selection as one step.
    @discardableResult
    private func update<T>(_ change: (inout ModelSelection) throws -> T) throws -> T {
        try lock.withLock {
            var s = readSelection()
            let result = try change(&s)
            try JSONEncoder().encode(s).write(to: stateURL, options: .atomic)
            return result
        }
    }


    public func fileURL(for model: CatalogModel) -> URL { directory.appendingPathComponent(model.file) }

    /// Installed means the file exists and was verified against this exact hash.
    public func isInstalled(_ model: CatalogModel) -> Bool {
        selection.verified[model.id] == model.sha256
            && FileManager.default.fileExists(atPath: fileURL(for: model).path)
    }

    /// Make `model` active and remember the one it replaces.
    public func activate(_ model: CatalogModel) throws {
        guard isInstalled(model) else { throw ModelStoreError.notInstalled(model.id) }
        try update { s in
            if s.activeID != model.id {
                s.previousID = s.activeID
                s.activeID = model.id
            }
        }
    }

    /// Swap back to the previous model. Returns the ID that is now active.
    @discardableResult
    public func revert() throws -> String {
        try update { s in
            guard let previous = s.previousID else { throw ModelStoreError.nothingToRevert }
            s.previousID = s.activeID
            s.activeID = previous
            return previous
        }
    }

    /// Register a file that is already in place, such as a model copied in by hand.
    /// It is hashed and only recorded if it matches.
    public func adoptExisting(_ model: CatalogModel) throws {
        let url = fileURL(for: model)
        try Self.verify(url, against: model)
        try update { $0.verified[model.id] = model.sha256 }
    }

    // MARK: Download and install

    /// Download, verify and install `model`. Does not change the active model.
    public func install(_ model: CatalogModel, progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws {
        if isInstalled(model) { return }
        let partial = directory.appendingPathComponent(model.file + ".partial")
        try? FileManager.default.removeItem(at: partial)
        do {
            try await downloader.download(model.url, to: partial, progress: progress)
            try Self.verify(partial, against: model)
            let final = fileURL(for: model)
            if FileManager.default.fileExists(atPath: final.path) {
                _ = try FileManager.default.replaceItemAt(final, withItemAt: partial)
            } else {
                try FileManager.default.moveItem(at: partial, to: final)
            }
        } catch {
            try? FileManager.default.removeItem(at: partial)
            throw error
        }
        try update { $0.verified[model.id] = model.sha256 }
    }

    /// Check size first (cheap), then stream the SHA-256.
    public static func verify(_ url: URL, against model: CatalogModel) throws {
        let size = (try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value ?? -1
        guard size == model.bytes else { throw ModelStoreError.sizeMismatch(expected: model.bytes, actual: size) }
        let actual = try sha256Hex(of: url)
        guard actual == model.sha256.lowercased() else {
            throw ModelStoreError.checksumMismatch(expected: model.sha256, actual: actual)
        }
    }

    public static func sha256Hex(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 4 << 20), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
