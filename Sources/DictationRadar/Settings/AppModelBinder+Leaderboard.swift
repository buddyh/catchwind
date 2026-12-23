import AppKit
import DictationCore

/// Fills `AppModel.leaderboard` from the radar manifest and opens a row's link.
extension AppModelBinder {
    func bindLeaderboard() {
        model.openLeaderboardLink = { [weak self] id in
            guard let self else { return }
            guard let link = self.model.leaderboard.first(where: { $0.id == id })?.link,
                  ["http", "https"].contains(link.scheme?.lowercased() ?? "") else { return }
            NSWorkspace.shared.open(link)
        }
    }

    func updateLeaderboard() {
        let rows = Self.leaderboardRows(
            entries: radar.manifestEntries,
            active: models.activeModel,
            catalog: models.catalog
        )
        if model.leaderboard != rows { model.leaderboard = rows }
        let updated = radar.leaderboardUpdated
        if model.leaderboardUpdated != updated { model.leaderboardUpdated = updated }
    }

    // MARK: Mapping

    /// Every entry as a row, best average WER first. The leaderboard can list
    /// one link for several models (a company's models, or streaming and
    /// batch variants), so each row gets its own ID and keeps its own score.
    /// Scores outside 0...100 come from a broken feed and are left out.
    static func leaderboardRows(entries: [RadarManifest.Entry], active: CatalogModel?,
                                catalog: RuntimeCatalog) -> [AppModel.LeaderboardRow] {
        let best = entries.enumerated()
            .filter { $0.element.averageWER.isFinite && (0...100).contains($0.element.averageWER) }
            // Ties keep the leaderboard's own order.
            .sorted { ($0.element.averageWER, $0.element.rank ?? .max, $0.offset)
                < ($1.element.averageWER, $1.element.rank ?? .max, $1.offset) }
            .map(\.element)
        // IDs that stay the same when rows move, so SwiftUI keeps each row's
        // state across refreshes: the link plus the board name, with a
        // counter only when both repeat.
        var used: [String: Int] = [:]

        return best.enumerated().map { index, entry in
            let (name, maker) = entry.name.flatMap(nameAndMaker(fromBoardName:))
                ?? nameAndMaker(for: entry.leaderboardId)
            return AppModel.LeaderboardRow(
                id: stableID(for: entry, used: &used),
                name: name,
                maker: maker,
                rank: entry.rank ?? index + 1, // the leaderboard's own rank when it gives one
                averageWER: entry.averageWER,
                rtfx: entry.rtfx,
                released: entry.released.flatMap(releaseDate(from:)),
                license: entry.license,
                parameters: entry.parameters,
                downloadBytes: file(for: entry, active: active, catalog: catalog)?.bytes,
                publishedBytes: entry.runtime == nil ? entry.weightsBytes : nil,
                link: leaderboardLink(for: entry.leaderboardId),
                availability: availability(of: entry, active: active, catalog: catalog)
            )
        }
    }

    private static func stableID(for entry: RadarManifest.Entry, used: inout [String: Int]) -> String {
        let base = "\(entry.leaderboardId)|\(entry.name ?? "")"
        let n = used[base, default: 0]
        used[base] = n + 1
        return n == 0 ? base : "\(base)#\(n + 1)"
    }

    /// The file to show for a row: the active one when it is a version of this model.
    private static func file(for entry: RadarManifest.Entry, active: CatalogModel?,
                             catalog: RuntimeCatalog) -> CatalogModel? {
        guard entry.runtime != nil else { return nil }
        if let active, active.leaderboardId == entry.leaderboardId, catalog.model(id: active.id) == active { return active }
        return entry.runtime
    }

    private static func availability(of entry: RadarManifest.Entry, active: CatalogModel?,
                                     catalog: RuntimeCatalog) -> AppModel.LeaderboardRow.Availability {
        // In use only for the exact file that is active, not another revision.
        if let active, file(for: entry, active: active, catalog: catalog) == active { return .inUse }
        if let runtime = entry.runtime {
            // Only a file this build knows exactly can run; anything else waits for an update.
            return catalog.model(id: runtime.id) == runtime ? .runsHere(modelID: runtime.id) : .needsAppUpdate
        }
        return entry.isCloudOnly ? .cloudOnly : .openWeights
    }

    /// A Hugging Face ID links to its model card; a URL ID is the link.
    static func leaderboardLink(for id: String) -> URL? {
        if isURL(id) { return URL(string: id) }
        return URL(string: "https://huggingface.co/\(id)")
    }

    private static func isURL(_ id: String) -> Bool {
        id.hasPrefix("https://") || id.hasPrefix("http://")
    }

    /// The leaderboard's own label: "speechmatics/melia-1" gives
    /// ("melia-1", "speechmatics"). A note in parentheses stays with the name.
    static func nameAndMaker(fromBoardName label: String) -> (name: String, maker: String?)? {
        let trimmed = label.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        let parts = trimmed.split(separator: "/", maxSplits: 1).map(String.init)
        return parts.count == 2 && !parts[0].contains(" ") ? (parts[1], parts[0]) : (trimmed, nil)
    }

    /// "nvidia/parakeet-tdt-0.6b-v3" gives ("parakeet-tdt-0.6b-v3", "nvidia").
    /// A URL gives a tidy host name, or the model name in its path when it
    /// names one ("docs.mistral.ai/models/voxtral-mini-…" gives
    /// ("voxtral-mini-…", "mistral.ai")), so two services from one company
    /// don't look the same.
    static func nameAndMaker(for id: String) -> (name: String, maker: String?) {
        guard isURL(id), let url = URL(string: id), let rawHost = url.host() else {
            let parts = id.split(separator: "/", maxSplits: 1).map(String.init)
            return parts.count == 2 ? (parts[1], parts[0]) : (id, nil)
        }
        let host = tidyHost(rawHost)
        let path = url.path().split(separator: "/").map(String.init)
        if host == "github.com", path.count >= 2 {
            return (path[1], path[0])
        }
        let candidates = [url.fragment()].compactMap { $0 } + path.reversed()
        if let slug = candidates.first(where: looksLikeModelName) {
            return (slug, host)
        }
        return (host, nil)
    }

    private static func tidyHost(_ host: String) -> String {
        let generic: Set<String> = ["www", "docs", "platform", "learn", "developer", "api", "labs", "ai"]
        var parts = host.lowercased().split(separator: ".").map(String.init)
        while parts.count > 2, generic.contains(parts[0]) { parts.removeFirst() }
        return parts.joined(separator: ".")
    }

    /// A path part that names a model, like "steno-v1-preview" or
    /// "rumble-2": it has a digit and a run of at least three letters.
    private static func looksLikeModelName(_ part: String) -> Bool {
        guard part.contains(where: \.isNumber) else { return false }
        return part.split(whereSeparator: { !$0.isLetter }).contains { $0.count >= 3 }
    }

    /// "2026-12-04" as a date in the user's calendar, so it shows as that day.
    static func releaseDate(from text: String) -> Date? {
        let parts = text.prefix(10).split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return Calendar.current.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }
}
