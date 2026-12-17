import Foundation

/// Picks which radar manifest to trust: the one shipped in the app, or a newer
/// one fetched since. A fetched manifest is used only if it decodes, has the
/// schema this build understands, and is not older than the bundled one.
public enum ManifestSource {
    public static let supportedSchema = 1

    public static func choose(bundled: Data?, fetched: Data?) -> RadarManifest? {
        let b = bundled.flatMap(decodeSupported)
        let f = fetched.flatMap(decodeSupported)
        switch (b, f) {
        case let (b?, f?): return f.generatedAt >= b.generatedAt ? f : b // ISO 8601 UTC sorts as text
        case let (b?, nil): return b
        case let (nil, f?): return f
        case (nil, nil): return nil
        }
    }

    static func decodeSupported(_ data: Data) -> RadarManifest? {
        guard let m = try? RadarManifest.decode(data), m.schema == supportedSchema else { return nil }
        return m
    }
}
