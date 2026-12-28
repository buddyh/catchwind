import Foundation

/// A catalog asset is data. Executable code only comes from the app itself.
public struct ModelAsset: Codable, Equatable, Sendable {
    public let path: String
    public let url: URL
    public let sha256: String
    public let bytes: Int64

    public init(path: String, url: URL, sha256: String, bytes: Int64) {
        self.path = path
        self.url = url
        self.sha256 = sha256
        self.bytes = bytes
    }
}

/// One leaderboard entry joined to a pinned file or a verified set of model files.
public struct CatalogModel: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var leaderboardId: String
    public var displayName: String
    public var license: String
    public var languages: [String]
    public var minEngine: String
    public var quant: String
    public var file: String
    public var revision: String
    public var url: URL
    public var sha256: String
    public var bytes: Int64
    public var assets: [ModelAsset]?
    /// Optional working-memory floor for a reviewed checkpoint, independent of its download size.
    public var minimumMemoryGiB: Int?

    public init(id: String, leaderboardId: String, displayName: String, license: String,
                languages: [String], minEngine: String, quant: String, file: String,
                revision: String, url: URL, sha256: String, bytes: Int64, assets: [ModelAsset]? = nil) {
        self.id = id
        self.leaderboardId = leaderboardId
        self.displayName = displayName
        self.license = license
        self.languages = languages
        self.minEngine = minEngine
        self.quant = quant
        self.file = file
        self.revision = revision
        self.url = url
        self.sha256 = sha256
        self.bytes = bytes
        self.assets = assets
    }
}

public struct RuntimeCatalog: Codable, Equatable, Sendable {
    public var schema: Int
    public var engine: String
    public var engineVersion: String
    public var models: [CatalogModel]
    /// Measured on Macs. Missing in older catalogs.
    public var macSpeeds: MacSpeeds?

    public static func decode(_ data: Data) throws -> RuntimeCatalog {
        try JSONDecoder().decode(RuntimeCatalog.self, from: data)
    }

    public func model(id: String) -> CatalogModel? { models.first { $0.id == id } }
}
