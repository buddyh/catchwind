import Foundation
import Testing
@testable import DictationCore

@Suite struct SpeechBackendTests {
    private func catalog() throws -> RuntimeCatalog {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        return try RuntimeCatalog.decode(Data(contentsOf: root.appendingPathComponent("data/runtime-catalog.json")))
    }

    @Test func olderSystemsStillHaveGGUFAndSherpa() throws {
        let source = try catalog()
        let on14 = source.availableOnThisMac(macOSMajor: 14)
        let on15 = source.availableOnThisMac(macOSMajor: 15)
        #expect(on14.models.allSatisfy { $0.backend != .phonon })
        #expect(on14.model(id: "cohere-transcribe-2.0-nano")?.backend == .transcribe)
        #expect(on14.model(id: "speedasr-v1-65m")?.backend == .sherpa)
        #expect(on15.model(id: "phonon-2.5-english")?.backend == .phonon)
        #expect(on15.models.contains { $0.backend == .mlx } == (SpeechBackend.mlxHelper != nil))
        if ProcessInfo.processInfo.physicalMemory < 16 << 30 {
            #expect(on15.model(id: "aispeech-asr-1206") == nil)
        }
    }

    @Test func eachEngineHasItsOwnVersionAndLayout() throws {
        let list = try catalog()
        var file = try #require(list.model(id: "phonon-2.5-english"))
        #expect(file.canRun(ggufVersion: "0.0.1", macOSMajor: 15))
        file.minEngine = "1.0.1"
        #expect(!file.canRun(ggufVersion: "9.0.0", macOSMajor: 15))
        file.minEngine = "1.0.0"
        file.file = "model.gguf"
        #expect(file.backend == nil)
        file.file = "model.unknown"
        #expect(file.backend == nil)
        file.assets = nil
        file.file = "model.phonon"
        #expect(!file.canRun(ggufVersion: "9.0.0", macOSMajor: 15))
        var sherpa = try #require(list.model(id: "speedasr-v1-65m"))
        sherpa.minEngine = "2.0.5"
        #expect(!sherpa.canRun(ggufVersion: "9.0.0", macOSMajor: 15))
    }

    @Test func allPackagesHavePinnedAndInternallyConsistentAssets() throws {
        let list = try catalog()
        for item in list.models where item.assets != nil {
            let assets = try ModelPackage(item).assets
            #expect(assets.allSatisfy { asset in
                asset.url.host == "huggingface.co" && asset.url.path.contains("/resolve/\(item.revision)/")
                    && asset.url.lastPathComponent == (asset.path as NSString).lastPathComponent
            })
            #expect(assets.allSatisfy { !["dylib", "so", "sh", "py", "exe"].contains($0.url.pathExtension) })
        }
    }

    @Test func olderScoreSnapshotConnectsToReviewedPackagesOnly() throws {
        guard #available(macOS 15, *) else { return }
        let list = try catalog()
        let package = try #require(list.model(id: "phonon-2.5-english"))
        let board = try loadFixtureManifest()
        let index = try #require(board.models.firstIndex { $0.leaderboardId == package.leaderboardId })
        #expect(board.models[index].runtime == nil)
        let linked = board.linkingPackages(from: list)
        #expect(linked.models.count == board.models.count)
        #expect(linked.models[index].runtime == package)
        #expect(linked.linkingPackages(from: list) == linked)
        let suggestions = RadarScorer.evaluate(manifest: board.addingVariants(from: list), activeRuntimeID: package.id)
        #expect(suggestions.upgrades.contains { $0.model.id == "cohere-transcribe-2.0-nano" })
        var duplicate = board
        duplicate.models.append(board.models[index])
        #expect(duplicate.addingVariants(from: list).entry(runtimeID: package.id) == nil)
        var cloud = board
        cloud.models[index].kind = "api"
        #expect(cloud.addingVariants(from: list).entry(runtimeID: package.id) == nil)
        var changed = linked
        changed.models[index].runtime?.revision = "changed"
        #expect(changed.linkingPackages(from: list).models[index].runtime != package)
    }

    @Test func onlyKnownFilesCanInfluenceRecommendations() throws {
        let list = try catalog()
        let active = "parakeet-tdt-0.6b-v3"
        let board = try loadFixtureManifest()
        func choices(_ manifest: RadarManifest) -> [String] {
            RadarScorer.evaluate(manifest: manifest.addingVariants(from: list), activeRuntimeID: active)
                .upgrades.map(\.model.id)
        }
        let current = choices(board)
        #expect(current.contains("cohere-transcribe-2.0-nano"))
        var altered = board
        var future = try #require(board.entry(runtimeID: "cohere-transcribe-2.0-nano"))
        future.leaderboardId = "example/future"
        future.averageWER = 0.3
        future.scores = Dictionary(uniqueKeysWithValues: board.datasets.map { ($0, 0.3) })
        future.runtime?.id = "future"
        future.runtime?.file = "future.gguf"
        future.runtime?.leaderboardId = future.leaderboardId
        future.runtime?.bytes = 110_000_000
        altered.models.insert(future, at: 0)
        #expect(choices(altered) == current)
        #expect(altered.addingVariants(from: list).entry(runtimeID: "future") == nil)
        altered.models[0].runtime = list.model(id: active)
        #expect(choices(altered) == current)
        altered.models[0].kind = "api"
        #expect(choices(altered) == current)
        altered.models[0].leaderboardId = try #require(list.model(id: active)).leaderboardId
        #expect(altered.addingVariants(from: list).entry(runtimeID: active) == nil)
        altered.models[0].kind = "open"
        #expect(altered.addingVariants(from: list).entry(runtimeID: active) == nil)
    }
}
