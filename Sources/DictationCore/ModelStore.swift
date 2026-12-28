import CryptoKit
import Darwin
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
    case isActive(String)
    case changedOnDisk(String)
    case invalidPackage
    case packageConflict
    case unverifiedPackage(String)

    public var errorDescription: String? {
        switch self {
        case .checksumMismatch: "The download didn't match its SHA-256. Nothing was installed."
        case .sizeMismatch: "The download was the wrong size. Nothing was installed."
        case let .notInstalled(id): "\(id) is not installed."
        case .nothingToRevert: "There is no previous model to go back to."
        case let .isActive(id): "\(id) is the active model. Switch to another model before deleting it."
        case let .changedOnDisk(id): "The file for \(id) changed since it was checked, so it was not deleted. Use Show in Finder to remove it."
        case .invalidPackage: "This model’s download list is invalid. Check for a Catchwind update."
        case .packageConflict: "A different file or folder is in the way. Check the Models folder in Finder before trying again."
        case let .unverifiedPackage(name):
            "Catchwind couldn’t verify the local copy. Choose Models → Show in Finder, move “\(name)” out of the Models folder, then click Download again."
        }
    }
}

/// What a file looked like when its SHA-256 was checked. If any of these
/// change, the file is treated as unverified until it is hashed again.
public struct VerifiedFile: Codable, Equatable, Sendable {
    public var sha256: String
    public var size: Int64
    public var modified: Double
    public var inode: UInt64

    public static func current(at url: URL, sha256: String) -> VerifiedFile? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              attrs[.type] as? FileAttributeType == .typeRegular,
              let size = (attrs[.size] as? NSNumber)?.int64Value,
              let modified = (attrs[.modificationDate] as? Date)?.timeIntervalSince1970,
              let inode = (attrs[.systemFileNumber] as? NSNumber)?.uint64Value else { return nil }
        return VerifiedFile(sha256: sha256, size: size, modified: modified, inode: inode)
    }
}

/// Which model is active, and which one to go back to.
public struct ModelSelection: Codable, Equatable, Sendable {
    public var activeID: String?
    public var previousID: String?
    /// Model IDs whose file passed the SHA-256 check, with the file's fingerprint at that time.
    public var verified: [String: VerifiedFile] = [:]
    /// Keep multi-file receipts separate so older versions can still read the single-file receipts.
    var verifiedPackages: [String: VerifiedPackage] = [:]
    /// User-chosen files live alongside the selection. Paths are always derived from the digest.
    public internal(set) var imports: [ImportedModel] = []

    public init(activeID: String? = nil, previousID: String? = nil) {
        self.activeID = activeID
        self.previousID = previousID
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        activeID = try c.decodeIfPresent(String.self, forKey: .activeID)
        previousID = try c.decodeIfPresent(String.self, forKey: .previousID)
        // Older or partial files lose only the verified list, which re-hashing restores.
        verified = (try? c.decodeIfPresent([String: VerifiedFile].self, forKey: .verified)) ?? [:]
        verifiedPackages = (try? c.decodeIfPresent([String: VerifiedPackage].self, forKey: .verifiedPackages)) ?? [:]
        imports = (try? c.decodeIfPresent([ImportedModel].self, forKey: .imports)) ?? []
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
    func update<T>(_ change: (inout ModelSelection) throws -> T) throws -> T {
        try lock.withLock {
            var s = readSelection()
            let result = try change(&s)
            try JSONEncoder().encode(s).write(to: stateURL, options: .atomic)
            return result
        }
    }

    public func fileURL(for model: CatalogModel) -> URL {
        guard model.assets != nil else { return directory.appendingPathComponent(model.file) }
        // Never expose an untrusted catalog path outside the store, even for a rejected package.
        let name = ModelPackage.validName(model.file) ? model.file : ".invalid-package"
        return directory.appendingPathComponent(name, isDirectory: true)
    }

    /// Installed means the file was verified against this exact hash and has
    /// not changed since (same size, modification time and inode).
    public func isInstalled(_ model: CatalogModel) -> Bool {
        if model.assets != nil {
            guard ModelPackage.isDirectory(directory), let receipt = selection.verifiedPackages[model.id],
                  let package = try? ModelPackage(model) else { return false }
            return package.matches(receipt, at: fileURL(for: model))
        }
        guard let recorded = selection.verified[model.id], recorded.sha256 == model.sha256 else { return false }
        return VerifiedFile.current(at: fileURL(for: model), sha256: model.sha256) == recorded
    }

    /// True when a file sits under the model's name but isn't verified: copied
    /// in by hand, or changed after install. `adoptExisting` re-hashes it.
    public func hasUnverifiedFile(_ model: CatalogModel) -> Bool {
        if model.assets != nil {
            guard ModelPackage.isDirectory(directory), (try? ModelPackage(model)) != nil else { return false }
            return !isInstalled(model) && ModelPackage.occupied(at: fileURL(for: model))
        }
        return !isInstalled(model) && FileManager.default.fileExists(atPath: fileURL(for: model).path)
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

    /// Put back an earlier selection, keeping the verified list as it is now.
    public func restoreSelection(activeID: String?, previousID: String?) throws {
        try update { s in
            s.activeID = activeID
            s.previousID = previousID
        }
    }

    /// Delete a model's file and forget its verified record, as one step under
    /// the selection lock. The active model can't be removed. If it was the
    /// previous model, there is nothing left to revert to.
    public func remove(_ model: CatalogModel) throws {
        if model.assets != nil {
            let package = try ModelPackage(model)
            guard ModelPackage.isDirectory(directory) else { throw ModelStoreError.packageConflict }
            try update { s in
                guard s.activeID != model.id else { throw ModelStoreError.isActive(model.id) }
                try package.remove(at: fileURL(for: model), receipt: s.verifiedPackages[model.id])
                s.verifiedPackages[model.id] = nil
                if s.previousID == model.id { s.previousID = nil }
            }
            return
        }
        try update { s in
            guard s.activeID != model.id else { throw ModelStoreError.isActive(model.id) }
            let url = fileURL(for: model)
            if let attributes = try? FileManager.default.attributesOfItem(atPath: url.path) {
                // Only delete the exact file that was verified: never a folder,
                // a link or a file that was swapped in since.
                guard attributes[.type] as? FileAttributeType == .typeRegular,
                      let recorded = s.verified[model.id],
                      VerifiedFile.current(at: url, sha256: model.sha256) == recorded else {
                    throw ModelStoreError.changedOnDisk(model.id)
                }
                // unlink removes one file and fails on a folder, so a folder
                // swapped in after the check is never deleted recursively.
                guard unlink(url.path) == 0 || errno == ENOENT else {
                    throw ModelStoreError.changedOnDisk(model.id)
                }
            }
            s.verified[model.id] = nil
            if model.isLocal { s.imports.removeAll { $0.sha256 == model.sha256 } }
            if s.previousID == model.id { s.previousID = nil }
        }
    }

    /// Register a file that is already in place, such as a model copied in by hand.
    /// It is hashed and only recorded if it matches.
    public func adoptExisting(_ model: CatalogModel) throws {
        let url = fileURL(for: model)
        if model.assets != nil {
            let package = try ModelPackage(model)
            guard ModelPackage.isDirectory(directory) else { throw ModelStoreError.packageConflict }
            guard ModelPackage.occupied(at: url) else { throw ModelStoreError.notInstalled(model.id) }
            // A local copy may contain unrelated files. Keep it intact and distinguish
            // its verification failure from the integrity check on a new download.
            let receipt: VerifiedPackage
            do { receipt = try package.verify(at: url) }
            catch { throw ModelStoreError.unverifiedPackage(model.file) }
            try update { state in
                guard package.matches(receipt, at: url) else { throw ModelStoreError.unverifiedPackage(model.file) }
                state.verifiedPackages[model.id] = receipt
            }
            return
        }
        // Fingerprint first: if the file changes while it is hashed, don't record it.
        guard let before = VerifiedFile.current(at: url, sha256: model.sha256) else {
            throw ModelStoreError.notInstalled(model.id)
        }
        try Self.verify(url, against: model)
        try record(model, expected: before)
    }

    private func record(_ model: CatalogModel, expected: VerifiedFile? = nil) throws {
        guard let fingerprint = VerifiedFile.current(at: fileURL(for: model), sha256: model.sha256),
              expected == nil || expected == fingerprint else {
            throw ModelStoreError.notInstalled(model.id)
        }
        try update { $0.verified[model.id] = fingerprint }
    }

    // MARK: Download and install

    /// Download, verify and install `model`. Does not change the active model.
    public func install(_ model: CatalogModel, progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws {
        if isInstalled(model) { return }
        guard !model.isLocal else { throw ModelImportError.missing }
        if model.assets != nil {
            try await installPackage(model, downloader: downloader, progress: progress)
            return
        }
        guard model.backend == .transcribe, (model.file as NSString).lastPathComponent == model.file,
              ModelPackage.isDirectory(directory) else { throw ModelStoreError.invalidPackage }
        let final = fileURL(for: model)
        let before = VerifiedFile.current(at: final, sha256: model.sha256)
        if before == nil, (try? FileManager.default.attributesOfItem(atPath: final.path)) != nil {
            throw ModelStoreError.packageConflict
        }
        var stage = try ModelDownloadStage(for: directory)
        defer { stage.cleanup() }
        let partial = stage.root.appendingPathComponent("download.gguf")
        var info = stat()
        guard lstat(partial.path, &info) == -1, errno == ENOENT else { throw ModelStoreError.packageConflict }
        try await downloader.download(model.url, to: partial, progress: progress)
        try stage.didDownload(to: partial)
        try Task.checkCancellation()
        guard let checked = VerifiedFile.current(at: partial, sha256: model.sha256) else {
            throw ModelStoreError.packageConflict
        }
        try Self.verify(partial, against: model)
        guard ModelPackage.isDirectory(directory),
              VerifiedFile.current(at: partial, sha256: model.sha256) == checked else {
            throw ModelStoreError.packageConflict
        }
        if let before {
            // Repair an incomplete download only if the same regular file is still there.
            guard VerifiedFile.current(at: final, sha256: model.sha256) == before,
                  rename(partial.path, final.path) == 0 else { throw ModelStoreError.packageConflict }
        } else if renamex_np(partial.path, final.path, UInt32(RENAME_EXCL)) != 0 {
            throw ModelStoreError.packageConflict
        }
        try record(model, expected: checked)
    }

    /// Check size first (cheap), then stream the SHA-256.
    public static func verify(_ url: URL, against model: CatalogModel) throws {
        if model.assets != nil {
            _ = try ModelPackage(model).verify(at: url)
            return
        }
        try verify(url, bytes: model.bytes, sha256: model.sha256)
    }

    static func verify(_ url: URL, bytes: Int64, sha256: String) throws {
        let size = (try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value ?? -1
        guard size == bytes else { throw ModelStoreError.sizeMismatch(expected: bytes, actual: size) }
        let actual = try sha256Hex(of: url)
        guard actual == sha256.lowercased() else {
            throw ModelStoreError.checksumMismatch(expected: sha256, actual: actual)
        }
    }

    public static func sha256Hex(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        // FileHandle can keep autoreleased buffers until the surrounding task
        // returns. Drain each one before reading the next multi-megabyte chunk.
        while true {
            let didRead = try autoreleasepool {
                guard let chunk = try handle.read(upToCount: 4 << 20), !chunk.isEmpty else { return false }
                hasher.update(data: chunk)
                return true
            }
            if !didRead { break }
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
