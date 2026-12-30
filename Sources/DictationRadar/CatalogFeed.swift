import DictationCore
import Foundation

/// Updates catalog metadata only. An unavailable feed never blocks local dictation.
struct CatalogFeed: Sendable {
    static let live = CatalogFeed(
        cache: ModelLocator.supportDirectory.appendingPathComponent("Radar/catalog-v1.json"),
        publicKey: Data(base64Encoded: "yY10zLDMR2xL998Mp9ltyt2GqWYJ7xTccvuCJlA8/eo=")!
    )
    let cache: URL
    let publicKey: Data

    func cached(for bundled: RuntimeCatalog) -> CatalogUpdate? {
        guard let data = try? Data(contentsOf: cache) else { return nil }
        return try? CatalogUpdate.verified(data, publicKey: publicKey, bundled: bundled)
    }

    func accept(_ data: Data, bundled: RuntimeCatalog) throws -> RuntimeCatalog {
        let update = try CatalogUpdate.verified(data, publicKey: publicKey, bundled: bundled)
        if let previous = cached(for: bundled) {
            if previous.sequence == update.sequence, previous.models == update.models {
                return previous.applying(to: bundled)
            }
            guard update.extends(previous) else { throw ModelStoreError.invalidPackage }
        }
        try FileManager.default.createDirectory(at: cache.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: cache, options: .atomic)
        return update.applying(to: bundled)
    }

    /// Refresh independently even on a 304 for scores. Bound the transfer
    /// before decoding, including responses without a Content-Length.
    func refresh(beside scores: URL, bundled: RuntimeCatalog, session: URLSession = .shared) async throws -> RuntimeCatalog {
        let url = scores.deletingLastPathComponent().appendingPathComponent("catalog-v1.json")
        guard url.scheme == "https" else { throw URLError(.badURL) }
        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        let (bytes, response) = try await session.bytes(for: request)
        defer { bytes.task.cancel() }
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              http.expectedContentLength <= CatalogUpdate.maximumBytes else { throw URLError(.badServerResponse) }
        var data = Data()
        for try await byte in bytes {
            guard data.count < CatalogUpdate.maximumBytes else { throw URLError(.dataLengthExceedsMaximum) }
            data.append(byte)
        }
        return try accept(data, bundled: bundled)
    }
}
