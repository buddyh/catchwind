import Foundation
import Testing
@testable import DictationCore
@testable import DictationRadar

@MainActor @Suite struct PackageLeaderboardTests {
    private let rumble = "rumble-2-flash"
    private let speed = "speedasr-v1-65m"
    private let english = "phonon-2.5-english"
    private let multilingual = "phonon-2.5"

    /// Exercise the shipped language declarations with fixed scores. No live feed, cache or downloads.
    private func fixtures() throws -> (RuntimeCatalog, RadarManifest) {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        var catalog = try RuntimeCatalog.decode(Data(contentsOf: root.appendingPathComponent("data/runtime-catalog.json")))
        let packages = try [rumble, speed, english, multilingual].map { id in
            try #require(catalog.model(id: id))
        }
        catalog.models = packages
        let entries = packages.enumerated().map { index, file in
            let score = Double(index + 1)
            return RadarManifest.Entry(leaderboardId: file.leaderboardId, averageWER: score,
                                       scores: ["speech": score], kind: "open")
        }
        let manifest = RadarManifest(schema: 1, generatedAt: "2026-01-01T00:00:00Z",
                                     source: .init(name: "Test", space: "offline", leaderboardVersion: "1"),
                                     engine: .init(name: catalog.engine, version: catalog.engineVersion),
                                     datasets: ["speech"], guardSets: [], models: entries.reversed())
        return (catalog, manifest)
    }

    @Test func supportedLanguagesFilterTheSameRankedRowsAsTheSettingsPane() throws {
        let (catalog, board) = try fixtures()
        let flash = try #require(catalog.model(id: rumble))
        #expect(Set(flash.languages).count == 30)
        #expect(catalog.model(id: speed)?.languages == ["en"])
        #expect(catalog.model(id: english)?.languages == ["en"])
        let entries = board.linkingPackages(from: catalog).models
        func visible(_ language: String) -> [String] {
            AppModelBinder.leaderboardRows(entries: entries, active: catalog.model(id: speed), catalog: catalog,
                                            language: language, installedIDs: [speed, english],
                                            datasets: board.datasets).map(\.id)
        }
        if #available(macOS 15, *) {
            #expect(visible("en") == [rumble, speed, english, multilingual])
            #expect(visible("de") == [rumble, multilingual])
            #expect(visible("es") == [rumble, multilingual])
        } else {
            #expect(visible("en") == [rumble, speed])
            #expect(visible("de") == [rumble])
            #expect(visible("es") == [rumble])
        }
        for code in flash.languages {
            #expect(visible(code).contains(rumble))
        }
        #expect(visible("unsupported").isEmpty)
    }

    @Test func anInstalledOrPrelinkedModelCannotBypassEngineAvailability() throws {
        let (catalog, board) = try fixtures()
        let pinned = board.linkingPackages(from: catalog).models
        let older = catalog.availableOnThisMac(macOSMajor: 14)
        let visible = AppModelBinder.leaderboardRows(entries: pinned, active: catalog.model(id: english),
                                                     catalog: older, installedIDs: [english, multilingual],
                                                     datasets: board.datasets)
        #expect(visible.map(\.id) == [rumble, speed])

        // Keep the runtime identical in the catalog and feed so only the backend check can reject it.
        let original = try #require(catalog.model(id: rumble))
        var entry = try #require(board.models.first { $0.leaderboardId == original.leaderboardId })
        var newer = original
        newer.minEngine = "999.0.0"
        var unknown = original
        unknown.file = "unsupported.unknown"
        for file in [newer, unknown] {
            var unsupported = catalog
            unsupported.models = [file]
            entry.runtime = file
            #expect(AppModelBinder.leaderboardRows(entries: [entry], active: file, catalog: unsupported,
                                                   installedIDs: [file.id], datasets: board.datasets).isEmpty)
        }
    }
}
