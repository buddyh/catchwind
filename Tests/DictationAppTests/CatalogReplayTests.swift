import Foundation
import Testing
@testable import DictationCore
@testable import DictationRadar

/// Optional integration test. Use already downloaded originals, never the live model store.
@MainActor @Suite struct CatalogReplayTests {
    private struct Mirror: ModelDownloading {
        let sources: [URL: URL]
        func download(_ url: URL, to destination: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
            guard let source = sources[url] else { throw URLError(.notConnectedToInternet) }
            try FileManager.default.copyItem(at: source, to: destination)
            progress(1)
        }
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["CATCHWIND_REPLAY_FILES"] != nil))
    func newGGUFArrivesWhileDictationHasAWorkingModel() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let originals = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["CATCHWIND_REPLAY_FILES"]))
        let bundled = try RuntimeCatalog.decode(Data(contentsOf: root.appendingPathComponent("data/runtime-catalog.json")))
        let nano = try #require(bundled.model(id: ModelLocator.defaultModelID))
        let body = try Data(contentsOf: root.appendingPathComponent("radar/catalog-v1.json"))
        let feed = CatalogFeed(cache: folder.appendingPathComponent("catalog.json"), publicKey: CatalogFeed.live.publicKey)
        let update = try CatalogUpdate.verified(body, publicKey: feed.publicKey, bundled: bundled)
        let qwen = try #require(update.models.first { $0.id == "qwen3-asr-0.6b-gguf-q8_0" })
        let mirror = Mirror(sources: [nano.url: originals.appendingPathComponent(nano.file),
                                      qwen.url: originals.appendingPathComponent(qwen.file)])
        let engine = TranscriptionEngine()
        defer { engine.unload() }
        let store = folder.appendingPathComponent("Models")
        let manager = ModelManager(catalog: bundled.availableOnThisMac(), engine: engine, directory: store, downloader: mirror)
        try #require(await manager.select(nano) == nil)
        #expect(manager.catalog.model(id: qwen.id) == nil)
        let before = manager.store.selection
        manager.extendCatalog(try feed.accept(body, bundled: bundled))
        try #require(manager.catalog.model(id: qwen.id) == qwen)
        #expect(manager.isLoaded(nano) && manager.store.selection == before)
        #expect(await manager.select(qwen, allowDownload: false) != nil)
        #expect(!manager.store.isInstalled(qwen))
        try #require(await manager.select(qwen) == nil)
        let pcm = try SelfTest.loadWav16kMono(root.appendingPathComponent("Resources/clips/jfk-11s.wav"))
        let text = try await engine.transcribe(pcm)
        let reference = "And so my fellow Americans ask not what your country can do for you ask what you can do for your country"
        #expect(WordErrorRate.errors(reference: reference, hypothesis: text).percent == 0)
        await engine.unloadAndWait()
        let saved = try #require(feed.cached(for: bundled))
        let reopened = ModelManager(catalog: saved.applying(to: bundled), engine: engine, directory: store, downloader: mirror)
        await reopened.loadActiveAtLaunch()
        #expect(reopened.isLoaded(qwen) && reopened.revertTarget == nano)
        await engine.unloadAndWait()
        let fallback = ModelManager(catalog: bundled.availableOnThisMac(), engine: engine, directory: store, downloader: mirror)
        await fallback.loadActiveAtLaunch()
        try #require(fallback.isLoaded(nano) && fallback.savedModelUnavailable)
        fallback.extendCatalog(saved.applying(to: bundled))
        #expect(fallback.activeModel == nano && fallback.isLoaded(nano))
        #expect(fallback.store.selection.activeID == qwen.id && !fallback.canRevert)
        try #require(await fallback.select(qwen, allowDownload: false) == nil)
        #expect(fallback.activeModel == qwen && fallback.isLoaded(qwen))
        try #require(await fallback.revert() == nil)
        #expect(fallback.isLoaded(nano))
        await engine.unloadAndWait()
    }
}
