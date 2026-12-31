import AppKit
import Testing
@testable import DictationCore
@testable import DictationRadar

@MainActor @Suite struct LeaderboardTests {
    private let large = "cohere-transcribe-2.0"
    private let compact = "cohere-transcribe-2.0-q4"
    private let nano = "cohere-transcribe-2.0-nano"
    private let ultra = "parakeet-ultra"
    private let parakeet = "parakeet-tdt-0.6b-v3"

    private func fixtures() throws -> (RuntimeCatalog, RadarManifest) {
        let tests = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let catalog = tests.deletingLastPathComponent().appendingPathComponent("data/runtime-catalog.json")
        let board = tests.appendingPathComponent("DictationCoreTests/Fixtures/radar-v1.json")
        return (try RuntimeCatalog.decode(Data(contentsOf: catalog)), try RadarManifest.decode(Data(contentsOf: board)))
    }

    @Test func onlyCompatibleRankedFamiliesAppearInScoreOrder() throws {
        let (catalog, board) = try fixtures()
        let english = AppModelBinder.leaderboardRows(entries: board.models.reversed(), active: nil,
                                                       catalog: catalog, datasets: board.datasets)
        #expect(english.map(\.id) == [large, nano, ultra, parakeet])
        #expect(english.map(\.averageWER) == [4.97, 5.77, 6.56, 7.04])
        let french = AppModelBinder.leaderboardRows(entries: board.models, active: catalog.model(id: parakeet),
                                                      catalog: catalog, language: "fr", datasets: board.datasets)
        #expect(french.map(\.id) == [large, nano])
        #expect(AppModelBinder.leaderboardRows(entries: board.models, active: nil, catalog: catalog,
                                               language: "unsupported").isEmpty)
    }

    @Test func oneBenchmarkPerFamilyPrefersActiveThenInstalledFile() throws {
        let (catalog, board) = try fixtures()
        let entry = try #require(board.entry(runtimeID: large))
        func preferred(_ active: String?, installed: Set<String>) -> [AppModel.LeaderboardRow] {
            AppModelBinder.leaderboardRows(entries: [entry, entry], active: active.flatMap(catalog.model(id:)),
                                           catalog: catalog, installedIDs: installed, datasets: board.datasets)
        }
        let full = AppModel.LeaderboardRow(file: try #require(catalog.model(id: large)),
                                            entry: entry, speeds: catalog.macSpeeds)
        let small = AppModel.LeaderboardRow(file: try #require(catalog.model(id: compact)),
                                            entry: entry, speeds: catalog.macSpeeds)
        #expect(preferred(nil, installed: []) == [full])
        #expect(preferred(nil, installed: [compact]) == [small])
        #expect(preferred(compact, installed: [large, compact]) == [small])
        #expect(preferred(large, installed: [large, compact]) == [full])
    }

    @Test func invalidScoresAndUntrustedRuntimeCannotBorrowAPinnedFile() throws {
        let (catalog, board) = try fixtures()
        let entry = try #require(board.entry(runtimeID: large))
        let file = try #require(entry.runtime)
        func hidden(_ mutate: (inout RadarManifest.Entry) -> Void) -> Bool {
            var changed = entry
            mutate(&changed)
            return AppModelBinder.leaderboardRows(entries: [changed], active: file, catalog: catalog,
                                                   installedIDs: [compact], datasets: board.datasets).isEmpty
        }
        #expect(hidden { $0.kind = "api" })
        #expect(hidden { $0.leaderboardId = "another/model" })
        #expect(hidden { $0.runtime = nil })
        #expect(hidden { $0.runtime?.revision = "unrecognized" })
        #expect(hidden { $0.runtime?.url = URL(string: "https://example.invalid/other")! })
        #expect(hidden { $0.averageWER = .nan })
        #expect(hidden { $0.averageWER = 101 })
        #expect(hidden { $0.scores = [:] })
        #expect(hidden { $0.scores[board.datasets[0]] = -1 })
        var oldCatalog = catalog
        oldCatalog.engineVersion = "0.4.0"
        #expect(AppModelBinder.leaderboardRows(entries: [entry], active: nil, catalog: oldCatalog).isEmpty)
    }

    @Test func installedSwitchNeverDownloadsButExplicitDownloadUsesThePinnedURL() async throws {
        let (catalog, board) = try fixtures()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let downloads = OfflineDownloader()
        let manager = ModelManager(catalog: catalog, engine: TranscriptionEngine(), directory: folder, downloader: downloads)
        let name = "Catchwind.Leaderboard.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let model = AppModel(settings: SettingsStore(defaults: defaults))
        model.leaderboard = AppModelBinder.leaderboardRows(entries: board.models, active: nil, catalog: catalog)
        let candidate = try #require(catalog.model(id: nano))
        var sawProgress = false
        manager.onChange = {
            if manager.downloadFraction(for: candidate.id) != nil, model.switchingModelID == candidate.id {
                sawProgress = true
            }
        }
        defer { manager.onChange = nil }

        // The button was rendered while the file was present, but it has since disappeared.
        await AppModelBinder.switchRankedModel(nano, allowDownload: false, model: model, manager: manager)
        #expect(model.modelSwitchError == ModelStoreError.notInstalled(candidate.displayName).errorDescription)
        #expect(!sawProgress && !manager.isBusy)
        #expect(await downloads.requests.isEmpty)

        // Unranked files and stale language choices cannot be selected from the board.
        await AppModelBinder.switchRankedModel(compact, allowDownload: true, model: model, manager: manager)
        model.settings.language = "fr"
        await AppModelBinder.switchRankedModel(ultra, allowDownload: true, model: model, manager: manager)
        #expect(await downloads.requests.isEmpty)
        model.settings.language = "en"
        await AppModelBinder.switchRankedModel(nano, allowDownload: true, model: model, manager: manager)
        #expect(await downloads.requests == [candidate.url])
        #expect(sawProgress)
        #expect(model.modelSwitchError?.contains("connection") == true)
        #expect(model.canSwitchFromLeaderboard && !manager.isBusy && manager.activeModel == nil)
    }

    @Test func busyStatesDisableTheActionBeforeAnyDownload() async throws {
        let (catalog, board) = try fixtures()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let downloads = OfflineDownloader()
        let manager = ModelManager(catalog: catalog, engine: TranscriptionEngine(), directory: folder, downloader: downloads)
        let name = "Catchwind.Leaderboard.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let model = AppModel(settings: SettingsStore(defaults: defaults))
        model.leaderboard = AppModelBinder.leaderboardRows(entries: board.models, active: nil, catalog: catalog)
        func choose() async {
            await AppModelBinder.switchRankedModel(nano, allowDownload: true, model: model, manager: manager)
        }
        #expect(model.canSwitchFromLeaderboard)
        model.voiceRecordingPrompt = 0
        #expect(!model.canSwitchFromLeaderboard)
        await choose()
        model.voiceRecordingPrompt = nil
        model.comparing = true
        await choose()
        model.comparing = false
        model.fileTranscript = FileTranscript(url: folder, modelName: "Test", language: "en")
        await choose()
        model.fileTranscript = nil
        model.dictation = .listening
        await choose()
        model.dictation = .ready
        model.switchingModelID = large
        await choose()
        model.switchingModelID = nil
        manager.isTesting = true
        await choose()
        manager.isTesting = false
        manager.transcribingFile = true
        await choose()
        manager.transcribingFile = false
        manager.isDictating = { true }
        await choose()
        #expect(await downloads.requests.isEmpty)
        #expect(manager.activeModel == nil)
        #expect(model.modelSwitchError == nil)
    }

    @Test func aMenuOpenedBeforeAFileDisappearsKeepsItsOriginalAction() async throws {
        _ = NSApplication.shared
        var (catalog, _) = try fixtures()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        var candidate = try #require(catalog.model(id: nano))
        let file = folder.appendingPathComponent(candidate.file)
        let bytes = Data("fixture, never loaded".utf8)
        try bytes.write(to: file)
        candidate.bytes = Int64(bytes.count)
        candidate.sha256 = try ModelStore.sha256Hex(of: file)
        catalog.models = [candidate]
        let downloads = OfflineDownloader()
        let manager = ModelManager(catalog: catalog, engine: TranscriptionEngine(), directory: folder, downloader: downloads)
        try manager.store.adoptExisting(candidate)
        let menu = manager.buildMenu()
        let original = try #require(menu.items.first?.representedObject as? ModelManager.MenuSelection)
        #expect(original.id == nano && !original.allowDownload)
        try FileManager.default.removeItem(at: file)
        let error = await manager.select(candidate, allowDownload: original.allowDownload)
        #expect(error == ModelStoreError.notInstalled(candidate.displayName).errorDescription)
        #expect(await downloads.requests.isEmpty)
        let refreshed = try #require(manager.buildMenu().items.first)
        #expect((refreshed.representedObject as? ModelManager.MenuSelection)?.allowDownload == true)
        #expect(refreshed.title.contains("download and use"))
        manager.isDictating = { true }
        #expect(manager.buildMenu().items.first?.isEnabled == false)
    }
}

/// A deterministic failed transfer. No live downloads or personal files in tests.
private actor OfflineDownloader: ModelDownloading {
    private(set) var requests: [URL] = []
    func download(_ url: URL, to destination: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        requests.append(url)
        throw URLError(.notConnectedToInternet)
    }
}

@MainActor @Suite struct LeaderboardTradeoffTests {
    typealias Row = AppModel.LeaderboardRow
    @Test func matchingScoresAndUnavailableSpeed() {
        let rows = [
            Row(id: "accurate", averageWER: 4, bytes: 500, rtfx: 50),
            Row(id: "tie", averageWER: 4, bytes: 600, rtfx: 50),
            Row(id: "middle", averageWER: 5, bytes: 400, rtfx: 80),
            Row(id: "slower", averageWER: 5, bytes: 300, rtfx: 70),
            Row(id: "fast", averageWER: 6, bytes: 200, rtfx: 90),
            Row(id: "unknown", averageWER: 7, bytes: 100)
        ]
        let highlights = LeaderboardHighlights(rows)
        #expect(highlights.frontier == ["accurate", "tie", "middle", "fast"])
        #expect(highlights.label(for: rows[4]) == "Top ASR speed")
        #expect(highlights.label(for: rows[5]) == "Smallest file")
        #expect(LeaderboardOrder.speed.sorted(rows).map(\.id) == ["fast", "middle", "slower", "accurate", "tie", "unknown"])
        #expect(LeaderboardOrder.size.sorted(rows).first?.id == "unknown")
        #expect(LeaderboardOrder.accuracy.sorted(rows) == rows)
        #expect(LeaderboardHighlights([rows[4]]).label(for: rows[4]) == nil)
    }
}
