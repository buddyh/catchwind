import CryptoKit
import Darwin
import Foundation

struct VerifiedPackage: Codable, Equatable, Sendable {
    let sha256: String
    let files: [String: VerifiedFile]
}

/// A validated package layout. Only catalog data files can be installed or removed.
struct ModelPackage {
    let model: CatalogModel
    let assets: [ModelAsset]
    private let children: [String: Set<String>]

    static func validName(_ name: String) -> Bool {
        validComponent(name) && (name.hasSuffix(".phonon") || name.hasSuffix(".sherpa") || name.hasSuffix(".mlx"))
    }

    private static func validComponent(_ name: String) -> Bool {
        guard !name.isEmpty, name.utf8.count <= 255, !name.hasPrefix("."),
              !name.lowercased().hasSuffix(".partial"),
              !["selection.json", "selection.json.unreadable"].contains(name.lowercased()) else { return false }
        return name.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || ".-_".contains($0)) }
    }

    init(_ model: CatalogModel) throws {
        guard Self.validName(model.file), let assets = model.assets, !assets.isEmpty else {
            throw ModelStoreError.invalidPackage
        }
        var children: [String: Set<String>] = [:]
        var total: Int64 = 0
        for asset in assets {
            let parts = asset.path.components(separatedBy: "/")
            guard parts.count <= 32, parts.allSatisfy(Self.validComponent),
                  asset.url.scheme?.lowercased() == "https", asset.url.host?.isEmpty == false,
                  asset.url.user == nil, asset.url.password == nil,
                  asset.sha256.utf8.count == 64, asset.sha256.allSatisfy({ $0.isASCII && $0.isHexDigit }),
                  asset.bytes > 0, asset.bytes <= Int64.max - total else { throw ModelStoreError.invalidPackage }
            total += asset.bytes
            var parent = ""
            for part in parts {
                children[parent, default: []].insert(part)
                parent = parent.isEmpty ? part : "\(parent)/\(part)"
            }
        }
        // Reject duplicate files, case aliases on APFS, and file/directory collisions.
        let paths = assets.map(\.path) + children.keys
        guard Set(paths.map { $0.lowercased() }).count == paths.count,
              total == model.bytes, ModelStore.packageDigest(assets) == model.sha256.lowercased() else {
            throw ModelStoreError.invalidPackage
        }
        self.model = model
        self.assets = assets
        self.children = children
    }

    static func isDirectory(_ url: URL) -> Bool {
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        return attrs?[.type] as? FileAttributeType == .typeDirectory
    }

    /// A dangling link still occupies the destination. Only a missing name is safe to use.
    static func occupied(at url: URL) -> Bool {
        var info = stat()
        return lstat(url.path, &info) == 0 || errno != ENOENT
    }

    func createSubdirectories(in stage: inout ModelDownloadStage) throws {
        for path in children.keys.sorted() where !path.isEmpty {
            try stage.createDirectory(stage.root.appendingPathComponent(path))
        }
    }

    /// Check again between downloads. Another process may have replaced a parent directory.
    func destination(for asset: ModelAsset, at root: URL) throws -> URL {
        guard Self.isDirectory(root.deletingLastPathComponent()), Self.isDirectory(root) else {
            throw ModelStoreError.packageConflict
        }
        var parent = root
        for part in asset.path.components(separatedBy: "/").dropLast() {
            parent.appendPathComponent(part)
            guard Self.isDirectory(parent) else { throw ModelStoreError.packageConflict }
        }
        return root.appendingPathComponent(asset.path)
    }

    /// Check each parent before descending. A link to a valid package is never a package.
    private func hasExpectedLayout(at root: URL) -> Bool {
        for path in children.keys.sorted() {
            let url = path.isEmpty ? root : root.appendingPathComponent(path)
            guard let entries = try? ModelStore.packageContents(at: url),
                  entries == children[path] else { return false }
        }
        return true
    }

    func matches(_ receipt: VerifiedPackage, at root: URL) -> Bool {
        guard receipt.sha256 == model.sha256, receipt.files.count == assets.count,
              hasExpectedLayout(at: root) else { return false }
        return assets.allSatisfy { asset in
            guard let saved = receipt.files[asset.path], saved.size == asset.bytes else { return false }
            return VerifiedFile.current(at: root.appendingPathComponent(asset.path), sha256: asset.sha256) == saved
        }
    }

    func verify(at root: URL) throws -> VerifiedPackage {
        guard hasExpectedLayout(at: root) else { throw ModelStoreError.packageConflict }
        var files: [String: VerifiedFile] = [:]
        for asset in assets {
            files[asset.path] = try verify(asset, at: root)
        }
        return VerifiedPackage(sha256: model.sha256, files: files)
    }

    func verify(_ asset: ModelAsset, at root: URL) throws -> VerifiedFile {
        let url = try destination(for: asset, at: root)
        guard let before = VerifiedFile.current(at: url, sha256: asset.sha256) else {
            throw ModelStoreError.packageConflict
        }
        try ModelStore.verify(url, bytes: asset.bytes, sha256: asset.sha256)
        guard VerifiedFile.current(at: url, sha256: asset.sha256) == before else {
            throw ModelStoreError.changedOnDisk(model.id)
        }
        return before
    }

    func remove(at root: URL, receipt: VerifiedPackage?) throws {
        var info = stat()
        if lstat(root.path, &info) == -1, errno == ENOENT { return }
        guard let receipt, matches(receipt, at: root) else { throw ModelStoreError.changedOnDisk(model.id) }
        try removeKnownFiles(at: root, receipt: receipt)
    }

    /// Use only names from the validated catalog, anchored to open directories. Even a
    /// directory swapped in during cleanup cannot redirect deletion through a symlink.
    private func removeKnownFiles(at root: URL, receipt: VerifiedPackage) throws {
        let failure = ModelStoreError.changedOnDisk(model.id)
        func removeChild(_ name: String, path: String, in parent: Int32) throws {
            let entries = children[path]
            if let entries {
                let fd = openat(parent, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
                if fd == -1, errno == ENOENT { return }
                guard fd != -1 else { throw failure }
                defer { close(fd) }
                var metadata = stat()
                if fstatat(fd, ".DS_Store", &metadata, AT_SYMLINK_NOFOLLOW) == 0 {
                    guard metadata.st_mode & S_IFMT == S_IFREG,
                          unlinkat(fd, ".DS_Store", 0) == 0 || errno == ENOENT else { throw failure }
                } else if errno != ENOENT {
                    throw failure
                }
                for entry in entries {
                    let next = path.isEmpty ? entry : "\(path)/\(entry)"
                    try removeChild(entry, path: next, in: fd)
                }
            } else {
                var file = stat()
                guard let saved = receipt.files[path],
                      fstatat(parent, name, &file, AT_SYMLINK_NOFOLLOW) == 0,
                      file.st_mode & S_IFMT == S_IFREG,
                      file.st_ino == saved.inode, file.st_size == saved.size else { throw failure }
            }
            guard unlinkat(parent, name, entries == nil ? 0 : AT_REMOVEDIR) == 0 || errno == ENOENT else {
                throw failure
            }
        }
        let parent = open(root.deletingLastPathComponent().path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        guard parent != -1 else { throw failure }
        defer { close(parent) }
        try removeChild(root.lastPathComponent, path: "", in: parent)
    }
}

extension ModelStore {
    /// Names for an exact layout check. Only Finder's regular metadata file is optional.
    public static func packageContents(at directory: URL) throws -> Set<String> {
        guard ModelPackage.isDirectory(directory) else { throw ModelStoreError.packageConflict }
        var names = Set(try FileManager.default.contentsOfDirectory(atPath: directory.path))
        if names.remove(".DS_Store") != nil {
            let metadata = directory.appendingPathComponent(".DS_Store")
            guard VerifiedFile.current(at: metadata, sha256: "") != nil else { throw ModelStoreError.packageConflict }
        }
        return names
    }

    /// SHA-256 of the sorted checksum list. Paths and content, independent of download order or mirror.
    public static func packageDigest(_ assets: [ModelAsset]) -> String {
        var hash = SHA256()
        for asset in assets.sorted(by: { $0.path < $1.path }) {
            hash.update(data: Data("\(asset.sha256.lowercased())  \(asset.path)\n".utf8))
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    func installPackage(_ model: CatalogModel, downloader: ModelDownloading,
                        progress: @escaping @Sendable (Double) -> Void) async throws {
        let package = try ModelPackage(model)
        guard ModelPackage.isDirectory(directory) else { throw ModelStoreError.packageConflict }
        let final = fileURL(for: model)
        if ModelPackage.occupied(at: final) {
            // A copied package can be adopted, but never replace an unrecognized folder.
            try adoptExisting(model)
            progress(1)
            return
        }
        var stage = try ModelDownloadStage(for: directory)
        let staging = stage.root
        var published = false
        defer { if !published { stage.cleanup() } }
        try package.createSubdirectories(in: &stage)
        var files: [String: VerifiedFile] = [:]
        var completed: Int64 = 0
        for asset in package.assets {
            try Task.checkCancellation()
            let destination = try package.destination(for: asset, at: staging)
            var info = stat()
            guard lstat(destination.path, &info) == -1, errno == ENOENT else { throw ModelStoreError.packageConflict }
            try await downloader.download(asset.url, to: destination) { [completed] fraction in
                guard fraction.isFinite, fraction >= 0, fraction < 1 else { return }
                progress((Double(completed) + Double(asset.bytes) * fraction) / Double(model.bytes))
            }
            try stage.didDownload(to: destination)
            try Task.checkCancellation()
            files[asset.path] = try package.verify(asset, at: staging)
            completed += asset.bytes
            if completed < model.bytes { progress(Double(completed) / Double(model.bytes)) }
        }
        let receipt = VerifiedPackage(sha256: model.sha256, files: files)
        try Task.checkCancellation()
        try update { state in
            guard ModelPackage.isDirectory(directory), package.matches(receipt, at: staging) else {
                throw ModelStoreError.packageConflict
            }
            guard renamex_np(staging.path, final.path, UInt32(RENAME_EXCL)) == 0 else {
                if ModelPackage.occupied(at: final) { throw ModelStoreError.unverifiedPackage(model.file) }
                throw ModelStoreError.packageConflict
            }
            published = true
            state.verifiedPackages[model.id] = receipt
        }
        progress(1)
    }
}
