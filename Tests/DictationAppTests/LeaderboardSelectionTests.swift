import Foundation
import Testing
@testable import DictationCore
@testable import DictationRadar

@MainActor @Suite struct LeaderboardSelectionTests {
    private var root: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    private func catalog() throws -> RuntimeCatalog {
        try RuntimeCatalog.decode(Data(contentsOf: root.appendingPathComponent("data/runtime-catalog.json")))
    }

    @Test func damagedPackageReportsHowToRecoverWithoutChangingTheSelection() async throws {
        struct NoDownload: ModelDownloading {
            func download(_ url: URL, to destination: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
                Issue.record("A local conflict must be resolved before downloading")
                throw URLError(.notConnectedToInternet)
            }
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let catalog = try catalog()
        let candidate = try #require(catalog.model(id: "speedasr-v1-65m"))
        let manager = ModelManager(catalog: catalog, engine: TranscriptionEngine(), directory: folder,
                                   downloader: NoDownload())
        let package = manager.store.fileURL(for: candidate)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        let otherFile = package.appendingPathComponent("keep")
        try Data([42]).write(to: otherFile)
        try manager.store.restoreSelection(activeID: ModelLocator.defaultModelID, previousID: candidate.id)
        let before = manager.store.selection
        let message = try #require(await manager.download(candidate))
        #expect(message.contains(candidate.file) && message.contains("Show in Finder"))
        #expect(await manager.select(candidate) == message)
        #expect(await manager.select(candidate, allowDownload: false) == message)
        #expect(await manager.revert() == message)
        #expect(!manager.isBusy && manager.store.selection == before)
        #expect(try Data(contentsOf: otherFile) == Data([42]))
    }

    @Test func failedLoadLeavesAFileToRetryButMissingDownloadsDoNot() {
        #expect(AppModel.ModelStatus.activeNotLoaded.onDiskForLeaderboard)
        #expect(AppModel.ModelStatus.active.onDiskForLeaderboard)
        #expect(AppModel.ModelStatus.installed.onDiskForLeaderboard)
        #expect(!AppModel.ModelStatus.notInstalled.onDiskForLeaderboard)
        #expect(!AppModel.ModelStatus.downloading(0.5).onDiskForLeaderboard)
    }

    @Test func unavailableModelWithNoInstalledFallbackKeepsTheSavedSelection() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        var limited = try catalog()
        let saved = try #require(limited.models.first { $0.backend == .mlx })
        limited.models.removeAll { $0.backend == .mlx }
        let manager = ModelManager(catalog: limited, engine: TranscriptionEngine(), directory: folder)
        try manager.store.restoreSelection(activeID: saved.id, previousID: ModelLocator.defaultModelID)
        let before = manager.store.selection
        await manager.loadActiveAtLaunch()
        #expect(manager.savedModelUnavailable && manager.availabilityMessage != nil)
        #expect(manager.activeModel == nil && manager.previousModel == nil)
        #expect(!manager.isBusy && !manager.canRevert)
        #expect(manager.store.selection == before)
    }

    @Test func missingSavedFileDoesNotHideAnInstalledVariant() throws {
        let catalog = try catalog()
        let board = try RadarManifest.decode(Data(contentsOf:
            root.appendingPathComponent("Tests/DictationCoreTests/Fixtures/radar-v1.json")))
        let saved = try #require(catalog.model(id: "cohere-transcribe-2.0"))
        let entry = try #require(board.entry(runtimeID: saved.id))
        let installed = "cohere-transcribe-2.0-q4"
        let rows = AppModelBinder.leaderboardRows(entries: [entry], active: saved, catalog: catalog,
                                                   installedIDs: [installed], datasets: board.datasets)
        #expect(rows.map(\.id) == [installed])
    }

    @Test func languageChangedDuringDownloadKeepsBothFilesAndTheOldSelection() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let name = "Catchwind.Selection.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let model = AppModel(settings: SettingsStore(defaults: defaults))
        model.settings.language = "en"
        var catalog = try catalog()
        var old = try #require(catalog.model(id: "cohere-transcribe-2.0-nano"))
        var candidate = try #require(catalog.model(id: "parakeet-ultra"))
        let data = Data("offline model fixture".utf8)
        let file = folder.appendingPathComponent(old.file)
        try data.write(to: file)
        old.sha256 = try ModelStore.sha256Hex(of: file)
        old.bytes = Int64(data.count)
        candidate.sha256 = old.sha256
        candidate.bytes = old.bytes
        catalog.models = [old, candidate]
        let transfer = LanguageChangingDownload(data: data) { model.settings.language = "ja" }
        let manager = ModelManager(catalog: catalog, engine: TranscriptionEngine(), directory: folder,
                                   downloader: transfer)
        try manager.store.adoptExisting(old)
        try manager.store.activate(old)
        model.leaderboard = [.init(id: candidate.id, averageWER: 6.56, bytes: candidate.bytes)]
        await AppModelBinder.switchRankedModel(candidate.id, allowDownload: true, model: model, manager: manager)
        #expect(model.settings.language == "ja")
        #expect(manager.store.isInstalled(candidate) && manager.store.isInstalled(old))
        #expect(manager.activeModel == old && manager.previousModel == nil)
        #expect(model.modelSwitchError?.contains(DictationLanguage.name("ja")) == true)
        #expect(!manager.isBusy && model.switchingModelID == nil)
    }
}

private struct LanguageChangingDownload: ModelDownloading {
    let data: Data
    let changeLanguage: @MainActor @Sendable () -> Void

    func download(_ url: URL, to destination: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        try data.write(to: destination)
        await changeLanguage()
    }
}
