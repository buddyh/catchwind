import DictationCore
import Foundation

extension SelfTest {
    /// Exercise the UI's import, switching, recovery and restart paths in a disposable model store.
    @MainActor
    static func importRoundTrip(first: String, second: String) async -> Int32 {
        guard let catalog = ModelLocator.loadCatalog(), let clip = ABTester.clipURLs()?.long else { return 2 }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let engine = TranscriptionEngine()
        defer {
            engine.unload()
            try? FileManager.default.removeItem(at: folder)
        }
        let models = ModelManager(catalog: catalog, engine: engine, directory: folder)
        do {
            let pcm = try loadWav16kMono(clip)
            func verify(_ model: CatalogModel) async throws {
                guard models.isLoaded(model), models.activeModel == model,
                      try await !engine.transcribe(pcm).isEmpty else { throw ModelImportError.failedProbe }
                print("Transcribed the bundled clip with \(model.displayName)")
            }
            let a = try await models.addLocalModel(URL(fileURLWithPath: first))
            guard models.activeModel == nil else { return 1 }
            await models.select(a)
            try await verify(a)
            let b = try await models.addLocalModel(URL(fileURLWithPath: second))
            guard a != b, models.activeModel == a else { return 1 }
            models.isDictating = { true }
            await models.select(b)
            try await verify(a)
            models.isDictating = { false }
            await models.select(b)
            try await verify(b)
            models.isDictating = { true }
            await models.revert()
            try await verify(b)
            models.isDictating = { false }
            let broken = folder.appendingPathComponent("truncated.gguf")
            try Data(("GGUF" + String(repeating: "\0", count: 24)).utf8).write(to: broken)
            do {
                _ = try await models.addLocalModel(broken)
                return 1
            } catch ModelImportError.failedProbe {}
            try await verify(b)
            await models.revert()
            try await verify(a)
            engine.unload()
            let reopened = ModelManager(catalog: catalog, engine: engine, directory: folder)
            await reopened.loadActiveAtLaunch()
            guard reopened.activeModel == a, reopened.isLoaded(a), reopened.revertTarget == b else { return 1 }
            reopened.delete(b)
            guard reopened.revertTarget == nil, !reopened.store.isInstalled(b) else { return 1 }
            print("Passed import, switch, dictation guards, rejection, revert, restart and deletion.")
            return 0
        } catch {
            print("Model import check failed: \(error.localizedDescription)")
            return 1
        }
    }
}
