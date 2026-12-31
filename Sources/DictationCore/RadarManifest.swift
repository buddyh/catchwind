import Foundation

/// radar/v1.json, as written by scripts/radar/import_leaderboard.py.
public struct RadarManifest: Codable, Equatable, Sendable {
    public struct Source: Codable, Equatable, Sendable {
        public var name: String
        public var space: String
        public var leaderboardVersion: String
        public var lastUpdated: String?
    }

    public struct Engine: Codable, Equatable, Sendable {
        public var name: String
        public var version: String
    }

    public struct Entry: Codable, Equatable, Sendable {
        public var leaderboardId: String
        public var rank: Int?
        public var averageWER: Double
        public var rtfx: Double?
        /// Per-set WER. A missing or null set disqualifies the entry.
        public var scores: [String: Double?]
        /// The pinned artifact this app can run, or nil if none exists yet.
        public var runtime: CatalogModel?

        // Optional metadata, added by the importer from the Hugging Face
        // model API. Missing in older manifests and for cloud services.

        /// The name the leaderboard shows, e.g. "speechmatics/melia-1". Several
        /// rows can share one link, so this tells them apart.
        public var name: String?
        /// "open" for a model with public weights, "api" for a hosted service
        /// that can only be used over the network.
        public var kind: String?
        /// When the model was first published, as "YYYY-MM-DD".
        public var released: String?
        /// SPDX-style license id, e.g. "apache-2.0", "cc-by-4.0".
        public var license: String?
        /// Parameter count, when the weights report it.
        public var parameters: Int64?
        /// Size of the weights as their maker published them, when it is clear.
        /// A file converted for this app is usually smaller; see `runtime`.
        public var weightsBytes: Int64?
        /// Hugging Face downloads in the last 30 days.
        public var downloads: Int?

        /// True for a hosted service, which can never run on this Mac. Older
        /// manifests have no `kind`; there, an ID that is a web link is a service.
        public var isCloudOnly: Bool {
            guard let kind else { return leaderboardId.contains("://") }
            return kind == "api"
        }
    }

    public var schema: Int
    /// When the content last changed, as ISO 8601 UTC.
    public var generatedAt: String
    /// When the daily job last checked the leaderboard, in the same format.
    /// Missing in older manifests.
    public var checkedAt: String?
    public var source: Source
    public var engine: Engine
    public var datasets: [String]
    public var guardSets: [String]
    public var models: [Entry]

    public static func decode(_ data: Data) throws -> RadarManifest {
        try JSONDecoder().decode(RadarManifest.self, from: data)
    }

    /// Reads `generatedAt` and `checkedAt`. Nil when the text isn't a valid date.
    static func date(from text: String) -> Date? {
        try? Date(text, strategy: .iso8601)
    }

    public func entry(runtimeID: String) -> Entry? {
        models.first { $0.runtime?.id == runtimeID }
    }

    /// A reviewed download can arrive before the next daily score refresh.
    /// Only bind a unique open row without a usable runtime. A conflicting runtime,
    /// an ambiguous score or a similarly named import must never be substituted.
    public func linkingPackages(from catalog: RuntimeCatalog, bundled: RuntimeCatalog? = nil) -> RadarManifest {
        var result = self
        let byID = Dictionary(grouping: models.indices, by: { models[$0].leaderboardId })
        // Multiple files can share a score only when they are distinct approved
        // variants of one model. Conflicting copies of a score are ambiguous.
        let ambiguous = Set(byID.compactMap { id, indices -> String? in
            guard indices.count > 1, let first = indices.first else { return nil }
            let ids = indices.compactMap { models[$0].runtime?.id }
            guard Set(ids).count == indices.count, indices.allSatisfy({
                models[$0].averageWER == models[first].averageWER && models[$0].scores == models[first].scores
            }) else { return id }
            return nil
        })
        // Reject incompatible and future packages before comparing scores. An
        // unknown file must not push a real upgrade off the Pareto frontier.
        for (index, row) in models.enumerated() {
            guard let runtime = row.runtime else { continue }
            guard !ambiguous.contains(row.leaderboardId), !row.isCloudOnly, !runtime.isLocal,
                  row.leaderboardId == runtime.leaderboardId,
                  catalog.model(id: runtime.id) == runtime,
                  runtime.canRun(ggufVersion: catalog.engineVersion) else {
                result.models[index].runtime = nil
                continue
            }
        }
        for model in catalog.models where !model.isLocal {
            guard let matches = byID[model.leaderboardId], matches.count == 1, let i = matches.first,
                  models[i].kind == "open", result.models[i].runtime == nil,
                  model.canRun(ggufVersion: catalog.engineVersion) else { continue }
            // A known package can be missing on this Mac (for example, a
            // build without MLX). Only an exact bundled match permits fallback.
            if let existing = models[i].runtime {
                guard existing.leaderboardId == model.leaderboardId,
                      bundled?.model(id: existing.id) == existing,
                      catalog.model(id: existing.id) == nil else { continue }
            }
            result.models[i].runtime = model
        }
        return result
    }

    /// The manifest names one file per leaderboard row, but the catalog can hold
    /// several files of the same model, such as a 4-bit and an 8-bit version.
    /// This gives each extra file its own entry with that row's scores, so the
    /// scorer can compare them. Only for scoring: a list would show the row twice.
    public func addingVariants(from catalog: RuntimeCatalog, bundled: RuntimeCatalog? = nil) -> RadarManifest {
        var result = linkingPackages(from: catalog, bundled: bundled)
        for model in catalog.models where result.entry(runtimeID: model.id) == nil {
            guard var row = result.models.first(where: { $0.leaderboardId == model.leaderboardId }),
                  let original = row.runtime, !row.isCloudOnly, !model.isLocal,
                  model.canRun(ggufVersion: catalog.engineVersion),
                  original.leaderboardId == row.leaderboardId, catalog.model(id: original.id) == original else { continue }
            row.runtime = model
            result.models.append(row)
        }
        return result
    }
}
