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
    }

    public var schema: Int
    public var generatedAt: String
    public var source: Source
    public var engine: Engine
    public var datasets: [String]
    public var guardSets: [String]
    public var models: [Entry]

    public static func decode(_ data: Data) throws -> RadarManifest {
        try JSONDecoder().decode(RadarManifest.self, from: data)
    }

    public func entry(runtimeID: String) -> Entry? {
        models.first { $0.runtime?.id == runtimeID }
    }
}
