import Foundation

/// Picks which radar manifest to trust: the one shipped in the app, or a newer
/// one fetched since. A fetched manifest is used only if it decodes, has the
/// schema this build understands, and is not older than the bundled one.
public enum ManifestSource {
    public static let supportedSchema = 1

    public static func choose(bundled: Data?, fetched: Data?, retaining current: RadarManifest? = nil,
                              now: Date = Date()) -> RadarManifest? {
        // A missing or damaged cache must not discard a newer copy already in use.
        var b = current
        if let bundled = bundled.flatMap(decodeSupported), b == nil || canReplace(b, with: bundled, now: now) {
            b = bundled
        }
        guard var f = fetched.flatMap(decodeSupported) else { return b }
        // Retain a valid content date even when an old build saved an impossible
        // verification date. The next sync must verify this copy unconditionally.
        if let checked = f.checkedAt.flatMap(RadarManifest.date(from:)), checked > now + RadarDataAge.clockTolerance {
            f.checkedAt = nil
        }
        return canReplace(b, with: f, now: now) ? f : b
    }

    /// Never replace this Mac's newest scores with an older edge-cache response.
    public static func canReplace(_ current: RadarManifest?, with candidate: RadarManifest,
                                  now: Date = Date()) -> Bool {
        let latest = now + RadarDataAge.clockTolerance
        guard let next = RadarManifest.date(from: candidate.generatedAt), next <= latest,
              !candidate.models.isEmpty else { return false }
        if let checked = candidate.checkedAt.flatMap(RadarManifest.date(from:)), checked > latest { return false }

        // An earlier build could cache a date ahead of the clock. Ignore only the
        // invalid baseline: a bad check date must not allow older scores to win.
        guard let current, let previous = RadarManifest.date(from: current.generatedAt),
              previous <= latest else { return true }
        if next != previous { return next > previous }
        let verified = RadarDataAge(manifest: current, now: now).verifiedAt ?? .distantPast
        return (RadarDataAge(manifest: candidate, now: now).verifiedAt ?? .distantPast) >= verified
    }

    /// A cached timestamp rejected at launch may become valid before a retry.
    /// Compare against both copies using the clock at response time.
    public static func acceptsRefresh(_ data: Data, current: RadarManifest?, cache: Data?, now: Date) -> Bool {
        guard let candidate = decodeSupported(data),
              RadarDataAge(manifest: candidate, now: now).verifiedAt != nil,
              canReplace(current, with: candidate, now: now) else { return false }
        let onDisk = choose(bundled: nil, fetched: cache, now: now)
        return canReplace(onDisk, with: candidate, now: now)
    }

    static func decodeSupported(_ data: Data) -> RadarManifest? {
        guard let m = try? RadarManifest.decode(data), m.schema == supportedSchema else { return nil }
        return m
    }
}
