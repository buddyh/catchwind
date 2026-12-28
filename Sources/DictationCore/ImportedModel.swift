import Foundation

/// Private metadata for a local copy. Never persist the source path or trust a filename in JSON.
public struct ImportedModel: Codable, Equatable, Sendable {
    let sha256: String
    let bytes: Int64
    let name: String
    let languages: [String]

    func entry(in directory: URL, engine: String) -> CatalogModel? {
        guard sha256.utf8.count == 64, sha256.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
              bytes > 0 else { return nil }
        let id = "local-" + sha256
        let file = id + ".gguf"
        return CatalogModel(id: id, leaderboardId: id, displayName: name, license: "", languages: languages,
                            minEngine: engine, quant: "Imported", file: file, revision: sha256,
                            url: directory.appendingPathComponent(file), sha256: sha256, bytes: bytes)
    }
}

extension CatalogModel {
    /// Local models have no download URL and never inherit a similarly named model's benchmark.
    public var isLocal: Bool { url.isFileURL }
}

public enum ModelImportError: LocalizedError, Equatable {
    case notGGUF, failedProbe, timedOut, emptyResult, conflict, missing, managedSource

    public var errorDescription: String? {
        switch self {
        case .notGGUF: "Choose a complete .gguf speech model from a trusted source."
        case .failedProbe: "This file couldn't transcribe a test clip. Choose a single-file speech model built for transcribe.cpp."
        case .timedOut: "The test took over two minutes. Try a smaller speech model."
        case .emptyResult: "No words came back from the English test clip. Try a speech model that understands English."
        case .conflict: "A different file is in the way. Check the Models folder in Finder before importing again."
        case .missing: "The local copy is missing or changed. Import the original file again."
        case .managedSource: "Choose a separate copy outside Catchwind’s Models folder so you can keep the original."
        }
    }
}

extension ModelStore {
    /// Add locally tested files to the bundled list without touching the signed catalog.
    public func includingImports(_ bundled: RuntimeCatalog) -> RuntimeCatalog {
        var result = bundled
        var seen = Set(result.models.map(\.id))
        for item in selection.imports {
            guard let row = item.entry(in: directory, engine: bundled.engineVersion),
                  seen.insert(row.id).inserted else { continue }
            result.models.append(row)
        }
        return result
    }

    /// Probe a private, stable copy. The caller runs this off the UI thread and probes in a
    /// separate process. A failed check never replaces a file or changes the active model.
    public func importModel(from source: URL, catalog: RuntimeCatalog,
                            probe: (URL) throws -> [String]) throws -> CatalogModel {
        let fm = FileManager.default
        guard source.isFileURL, source.pathExtension.lowercased() == "gguf",
              let input = VerifiedFile.current(at: source, sha256: ""), input.size >= 24 else {
            throw ModelImportError.notGGUF
        }
        // Stage on the destination volume, in disposable storage even if the app quits mid-probe.
        let staging = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                 appropriateFor: directory, create: true)
        defer { try? fm.removeItem(at: staging) }
        let staged = staging.appendingPathComponent("candidate.gguf")
        try fm.copyItem(at: source, to: staged)
        guard let before = VerifiedFile.current(at: staged, sha256: ""), before.size == input.size else {
            throw ModelImportError.notGGUF
        }
        let handle = try FileHandle(forReadingFrom: staged)
        defer { try? handle.close() }
        guard try handle.read(upToCount: 4) == Data("GGUF".utf8) else { throw ModelImportError.notGGUF }
        let hash = try Self.sha256Hex(of: staged)
        let known = catalog.models.first { $0.sha256 == hash && $0.bytes == before.size }
        if let known, isInstalled(known) {
            try requireSeparateCopy(source, from: fileURL(for: known))
            return known
        }
        let languages = try probe(staged)
        guard before == VerifiedFile.current(at: staged, sha256: "") else { throw ModelImportError.conflict }
        let stem = source.deletingPathExtension().lastPathComponent
            .components(separatedBy: .controlCharacters).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let info = ImportedModel(sha256: hash, bytes: before.size,
                                 name: stem.isEmpty ? "Local speech model" : String(stem.prefix(96)),
                                 languages: languages)
        guard let model = known ?? info.entry(in: directory, engine: catalog.engineVersion) else {
            throw ModelImportError.notGGUF
        }
        let destination = fileURL(for: model)
        // An existing path may be an unrelated file, a link, or a copy whose receipt was lost.
        // Only adopt a matching, regular file. Never replace anything in this flow.
        if fm.fileExists(atPath: destination.path) {
            try requireSeparateCopy(source, from: destination)
            guard let existing = VerifiedFile.current(at: destination, sha256: hash),
                  (try? Self.verify(destination, against: model)) != nil,
                  existing == VerifiedFile.current(at: destination, sha256: hash) else {
                throw ModelImportError.conflict
            }
            try remember(model, info: info, fingerprint: existing)
        } else {
            try fm.moveItem(at: staged, to: destination)
            guard let installed = VerifiedFile.current(at: destination, sha256: hash),
                  installed.inode == before.inode, installed.size == before.size,
                  installed.modified == before.modified else { throw ModelImportError.conflict }
            do {
                try remember(model, info: info, fingerprint: installed)
            } catch {
                // Only roll back a new copy we still own. Never unlink a pre-existing model.
                if installed == VerifiedFile.current(at: destination, sha256: hash) {
                    try? fm.removeItem(at: destination)
                }
                throw error
            }
        }
        return model
    }

    private func requireSeparateCopy(_ source: URL, from destination: URL) throws {
        let keys: Set<URLResourceKey> = [.fileResourceIdentifierKey]
        guard let original = try source.resourceValues(forKeys: keys).fileResourceIdentifier,
              let stored = try destination.resourceValues(forKeys: keys).fileResourceIdentifier,
              !original.isEqual(stored) else { throw ModelImportError.managedSource }
    }

    private func remember(_ model: CatalogModel, info: ImportedModel, fingerprint: VerifiedFile) throws {
        try update { state in
            state.verified[model.id] = fingerprint
            if model.isLocal && !state.imports.contains(where: { $0.sha256 == info.sha256 }) {
                state.imports.append(info)
            }
        }
    }
}
