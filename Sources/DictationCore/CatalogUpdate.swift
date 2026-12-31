import CryptoKit
import Foundation

/// A separately signed list of additions. Scores, model folders and download
/// responses cannot authorize new files. Versions are cumulative and immutable.
public struct CatalogUpdate: Codable, Sendable {
    public let schema: Int
    public let sequence: Int
    public let models: [CatalogModel]
    public static let maximumBytes = 1_048_576

    private struct Envelope: Decodable {
        let payload: Data
        let signature: Data
    }

    /// Verify the original payload bytes before decoding any model definitions.
    public static func verified(_ data: Data, publicKey: Data, bundled: RuntimeCatalog) throws -> Self {
        guard data.count <= maximumBytes else { throw ModelStoreError.invalidPackage }
        let envelope = try JSONDecoder().decode(Envelope.self, from: data)
        let key = try Curve25519.Signing.PublicKey(rawRepresentation: publicKey)
        guard key.isValidSignature(envelope.signature, for: envelope.payload) else {
            throw ModelStoreError.invalidPackage
        }
        let update = try JSONDecoder().decode(Self.self, from: envelope.payload)
        guard update.schema == 1, update.sequence > 0, update.models.count <= 256 else {
            throw ModelStoreError.invalidPackage
        }
        var ids = Set<String>()
        var names = Set<String>()
        for model in update.models {
            guard ids.insert(model.id.lowercased()).inserted, names.insert(model.file.lowercased()).inserted,
                  model.acceptsDefinition(in: bundled) else { throw ModelStoreError.invalidPackage }
            // A later app may bundle a formerly remote file. Never shadow an
            // original or reuse its cache path under a different identity.
            for original in bundled.models where original.id.lowercased() == model.id.lowercased()
                || original.file.lowercased() == model.file.lowercased() {
                guard original == model else { throw ModelStoreError.invalidPackage }
            }
        }
        return update
    }

    /// Preserve active, previous and already installed downloads between refreshes.
    public func extends(_ prior: Self) -> Bool {
        sequence > prior.sequence && prior.models.allSatisfy(models.contains)
    }

    /// Filter only after checking the entire update, so a missing optional
    /// backend cannot hide a file collision or erase another compatible option.
    public func applying(to bundled: RuntimeCatalog) -> RuntimeCatalog {
        var result = bundled
        result.models += models.filter { bundled.model(id: $0.id) == nil }
        return result.availableOnThisMac()
    }
}

private extension CatalogModel {
    func acceptsDefinition(in bundled: RuntimeCatalog) -> Bool {
        func identifier(_ value: String) -> Bool {
            value.wholeMatch(of: /[A-Za-z0-9][A-Za-z0-9._-]{0,119}/) != nil
        }
        let repository = leaderboardId.components(separatedBy: "/")
        guard let backend, file.hasSuffix("." + backend.rawValue),
              identifier(id), identifier(file), !id.lowercased().hasPrefix("local-"),
              !file.lowercased().hasPrefix("local-"), repository.count == 2, repository.allSatisfy(identifier),
              revision.wholeMatch(of: /[0-9a-f]{40}/) != nil, sha256.wholeMatch(of: /[0-9a-f]{64}/) != nil,
              (1...68_719_476_736).contains(bytes), (1...1024).contains(minimumMemoryGiB ?? 1),
              RadarPolicy().allowedLicenses.contains(license), RadarScorer.versionAtLeast(minEngine, "0.0.0"),
              !languages.isEmpty, Set(languages).count == languages.count,
              languages.allSatisfy({ $0.wholeMatch(of: /[a-z]{2,3}/) != nil }),
              [displayName, quant].allSatisfy({ !$0.isEmpty && $0.count <= 120 &&
                  $0.rangeOfCharacter(from: .controlCharacters) == nil }) else { return false }

        // Pin URLs to a single HF repository and immutable revision. Local
        // filenames may differ from publisher names (e.g. Sherpa exports).
        let parts = url.path.components(separatedBy: "/")
        guard parts.count >= 5, identifier(parts[1]), identifier(parts[2]) else { return false }
        let base = "https://huggingface.co/\(parts[1])/\(parts[2])"
        func pinned(_ resource: URL) -> Bool {
            let prefix = "\(base)/resolve/\(revision)/"
            return resource.absoluteString.hasPrefix(prefix)
                && String(resource.absoluteString.dropFirst(prefix.count)).components(separatedBy: "/").allSatisfy(identifier)
        }
        if backend == .transcribe { return pinned(url) && url.pathExtension == "gguf" }
        guard url.absoluteString == "\(base)/tree/\(revision)", let package = try? ModelPackage(self),
              package.assets.allSatisfy({ pinned($0.url) && $0.url.pathExtension == ($0.path as NSString).pathExtension })
        else { return false }

        let paths = Set(package.assets.map(\.path))
        if backend == .sherpa && paths == ["encoder.onnx", "decoder.onnx", "joiner.onnx", "tokens.txt"] {
            return languages == ["en"]
        }
        // Reuse only layouts the app actually implements. Phonon's package
        // directory is named after the export, not the decoder.
        func layout(_ item: CatalogModel) -> Set<String> {
            Set((item.assets ?? []).map { asset in
                guard backend == .phonon, let first = asset.path.split(separator: "/").first,
                      first.hasSuffix(".mlpackage") else { return asset.path }
                return "model.mlpackage" + asset.path.dropFirst(first.count)
            })
        }
        if backend == .phonon {
            let roots = Set(paths.filter { $0.contains("/") }.compactMap { $0.split(separator: "/").first })
            guard roots.count == 1, roots.first?.hasSuffix(".mlpackage") == true else { return false }
        }
        return bundled.models.contains { template in
            template.backend == backend && layout(template) == layout(self)
                // Sherpa reports the language set of its layout at runtime.
                && (backend != .sherpa || Set(languages) == Set(template.languages))
                && Set(languages).isSubset(of: template.languages)
                && (minimumMemoryGiB ?? 1) >= (template.minimumMemoryGiB ?? 1)
        }
    }
}
