import DictationCore
import Foundation

extension AppModel.ModelStatus {
    /// An engine load failure still leaves the selected file available for retry.
    var onDiskForLeaderboard: Bool {
        switch self {
        case .active, .activeNotLoaded, .installed: true
        case .notInstalled, .downloading: false
        }
    }
}

extension AppModelBinder {
    func bindLeaderboard() {
        model.chooseLeaderboardModel = { [weak self] id, allowDownload in
            Task { @MainActor [weak self] in
                guard let self else { return }
                await Self.switchRankedModel(id, allowDownload: allowDownload, model: model, manager: models)
            }
        }
    }

    /// Resolve the selected ID against the current catalog again. Download consent
    /// comes from the button the user clicked, never from a later filesystem check.
    static func switchRankedModel(_ id: String, allowDownload: Bool,
                                  model: AppModel, manager: ModelManager) async {
        guard model.canSwitchFromLeaderboard, !manager.isBusy, !manager.isTesting, !manager.isDictating() else { return }
        guard model.leaderboard.contains(where: { $0.id == id }) || model.suggestion?.modelID == id,
              let file = manager.catalog.model(id: id),
              compatible(file, with: manager.catalog, language: model.settings.language) else {
            model.modelSwitchError = "This model is no longer available for your language. Choose another model."
            return
        }
        if manager.activeModel == file, manager.isLoaded(file) { return }
        model.modelSwitchError = nil
        model.importNote = nil
        model.switchingModelID = id
        defer { model.switchingModelID = nil }
        model.modelSwitchError = await manager.select(file, allowDownload: allowDownload,
                                                       requiredLanguage: { model.settings.language })
    }

    func updateLeaderboard() {
        let onDisk = Set(model.models.compactMap { row in
            row.status.onDiskForLeaderboard ? row.id : nil
        })
        let rows = Self.leaderboardRows(entries: radar.manifestEntries, active: models.activeModel,
                                        catalog: models.catalog, language: model.settings.language,
                                        installedIDs: onDisk, datasets: radar.leaderboardDatasets)
        if model.leaderboard != rows { model.leaderboard = rows }
        let updated = radar.leaderboardUpdated
        if model.leaderboardUpdated != updated { model.leaderboardUpdated = updated }
    }

    private static func compatible(_ file: CatalogModel, with catalog: RuntimeCatalog, language: String) -> Bool {
        !file.isLocal && file.languages.contains(language)
            && file.canRun(ggufVersion: catalog.engineVersion)
    }

    /// The upstream board scores a model family, not each quantization. Keep one
    /// result per family and prefer the user's active or already downloaded file.
    /// The manifest never grants permission to install a new URL or revision.
    static func leaderboardRows(entries: [RadarManifest.Entry], active: CatalogModel?,
                                catalog: RuntimeCatalog, language: String = "en",
                                installedIDs: Set<String> = [], datasets: [String] = []) -> [AppModel.LeaderboardRow] {
        var seen: Set<String> = []
        var ranked: [AppModel.LeaderboardRow] = []
        for entry in entries {
            guard let runtime = entry.runtime, !entry.isCloudOnly,
                  runtime.leaderboardId == entry.leaderboardId,
                  catalog.model(id: runtime.id) == runtime,
                  !runtime.isLocal, runtime.canRun(ggufVersion: catalog.engineVersion),
                  (0...100).contains(entry.averageWER),
                  datasets.allSatisfy({ dataset in
                      guard let score = entry.scores[dataset] ?? nil else { return false }
                      return (0...100).contains(score)
                  }),
                  seen.insert(entry.leaderboardId).inserted else { continue }

            let variants = catalog.models.filter {
                $0.leaderboardId == entry.leaderboardId && compatible($0, with: catalog, language: language)
            }
            // The saved selection can outlive its file after a move in Finder.
            guard let file = variants.first(where: { $0 == active && installedIDs.contains($0.id) })
                ?? variants.first(where: { installedIDs.contains($0.id) })
                ?? variants.first(where: { $0 == runtime }) ?? variants.first else { continue }
            ranked.append(.init(file: file, entry: entry, speeds: catalog.macSpeeds))
        }
        // Swift's stable sort retains the source order when error rates are equal.
        return ranked.sorted { $0.averageWER < $1.averageWER }
    }
}
