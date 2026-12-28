import Darwin
import DictationCore
import Foundation

extension SelfTest {
    /// Check the production switcher offline. Originals are read-only and only the private clones are changed.
    @MainActor
    static func engineRoundTrip(paths: [String]) async -> Int32 {
        struct Offline: ModelDownloading {
            func download(_ url: URL, to destination: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
                throw URLError(.notConnectedToInternet)
            }
        }
        guard (3...4).contains(paths.count), let catalog = ModelLocator.loadCatalog(), let clip = ABTester.clipURLs()?.long else {
            print("Expected the GGUF, Phonon and SpeedASR paths, an optional MLX path, and the bundled catalog and clip.")
            return 2
        }
        let sources = paths.map { URL(fileURLWithPath: $0) }
        let kinds: [SpeechBackend] = [.transcribe, .phonon, .sherpa, .mlx]
        let rows = zip(sources, kinds).compactMap { source, kind in
            catalog.models.first { $0.file == source.lastPathComponent && $0.backend == kind }
        }
        guard rows.count == paths.count, let tokens = rows[2].assets?.first(where: { $0.path == "tokens.txt" }) else {
            print("Expected catalog filenames in GGUF, Phonon, SpeedASR and optional MLX order.")
            return 2
        }
        let (gguf, phonon, sherpa) = (rows[0], rows[1], rows[2])
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent("catchwind-check-\(UUID().uuidString)")
        var stage = "creating the temporary model store"
        do {
            try fm.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            defer { try? fm.removeItem(at: folder) }
            let engine = TranscriptionEngine()
            defer { engine.unload() }
            let models = ModelManager(catalog: catalog, engine: engine, directory: folder, downloader: Offline())
            let pcm = try loadWav16kMono(clip)
            let failed = ModelImportError.failedProbe

            func clone(_ source: URL, to destination: URL) throws {
                guard clonefile(source.path, destination.path, UInt32(CLONE_NOFOLLOW)) == 0 else { throw failed }
            }
            for (source, row) in zip(sources, rows) {
                stage = "cloning and verifying \(row.backend?.name ?? "model")"
                let destination = models.store.fileURL(for: row)
                if let assets = row.assets {
                    // Check the exact tree before using any relative path from the catalog.
                    try ModelStore.verify(source, against: row)
                    for asset in assets {
                        let target = destination.appendingPathComponent(asset.path)
                        try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                        try clone(source.appendingPathComponent(asset.path), to: target)
                    }
                } else {
                    guard VerifiedFile.current(at: source, sha256: row.sha256)?.size == row.bytes else { throw failed }
                    try clone(source, to: destination)
                }
                try models.store.adoptExisting(row)
            }

            let reference = "And so my fellow Americans ask not what your country can do for you ask what you can do for your country"
            func checkFile(_ row: CatalogModel, using recognizer: TranscriptionEngine) async throws {
                stage = "transcribing a file with \(row.displayName)"
                let job = FileTranscript(url: clip, modelName: row.displayName, language: "en", detectsLanguage: row.detectsLanguage)
                await withCheckedContinuation { done in
                    job.start(engine: recognizer, vocabulary: Vocabulary(parsing: ""), wordForWord: false) { done.resume() }
                }
                guard job.state == .complete,
                      WordErrorRate.errors(reference: reference, hypothesis: job.text).percent <= 25 else { throw failed }
                job.showTimes = true
                guard job.text.hasPrefix("[0:00]") else { throw failed }
                print("File and time marks passed: \(row.displayName)")
            }

            func check(_ row: CatalogModel, on manager: ModelManager, using recognizer: TranscriptionEngine) async throws {
                guard manager.activeModel == row, manager.isLoaded(row), !manager.isBusy else { throw failed }
                let result = try await recognizer.transcribeNamingModel(pcm)
                guard result.modelPath == manager.store.fileURL(for: row).path,
                      WordErrorRate.errors(reference: reference, hypothesis: result.text).percent <= 25 else { throw failed }
            }
            func select(_ row: CatalogModel) async throws {
                stage = "switching to \(row.backend?.name ?? "model")"
                let start = ContinuousClock.now
                guard await models.select(row, allowDownload: false) == nil else { throw failed }
                let loaded = ContinuousClock.now
                try await check(row, on: models, using: engine)
                print(String(format: "%@ switch_ms=%.0f clip_ms=%.0f", row.backend?.name ?? "model",
                             (loaded - start) / .milliseconds(1), (ContinuousClock.now - loaded) / .milliseconds(1)))
                try await checkFile(row, using: engine)
            }

            try await select(gguf)
            stage = "refusing a switch during dictation"
            models.isDictating = { true }
            guard await models.select(phonon, allowDownload: false) != nil, models.isLoaded(gguf),
                  models.activeModel == gguf, models.previousModel == nil else { throw failed }
            models.isDictating = { false }

            // Simulate starting a dictation during the slow, first Core ML preparation.
            // The current engine must still run, and the completed preparation must wait.
            stage = "keeping dictation available during Core ML setup"
            var duringSetup: Task<Bool, Error>?
            let original = models.store.fileURL(for: gguf).path
            models.onChange = { [weak models] in
                guard let models, models.preparingModel == phonon, !models.isSwitching, models.isLoaded(gguf) else { return }
                models.isDictating = { true }
                duringSetup = Task {
                    let result = try await engine.transcribeNamingModel(pcm)
                    return result.modelPath == original && !result.text.isEmpty
                }
            }
            let interrupted = await models.select(phonon, allowDownload: false)
            models.onChange = nil
            guard let duringSetup, try await duringSetup.value, interrupted != nil,
                  models.activeModel == gguf else { throw failed }
            models.isDictating = { false }
            try await select(phonon)

            stage = "rejecting a missing or changed package file"
            let file = models.store.fileURL(for: sherpa).appendingPathComponent(tokens.path)
            let saved = folder.appendingPathComponent("saved-tokens")
            try fm.moveItem(at: file, to: saved)
            guard !models.store.isInstalled(sherpa), await models.select(sherpa, allowDownload: false) != nil,
                  models.isLoaded(phonon), models.previousModel == gguf else { throw failed }
            try Data(repeating: 0, count: Int(tokens.bytes)).write(to: file, options: .withoutOverwriting)
            guard await models.select(sherpa, allowDownload: false) != nil, !models.store.isInstalled(sherpa),
                  models.previousModel == gguf else { throw failed }
            try await check(phonon, on: models, using: engine)
            try fm.removeItem(at: file)
            try fm.moveItem(at: saved, to: file)
            try await select(sherpa)

            // A verified, incomplete fixture reaches the real Sherpa loader.
            // A rejected load must leave the working selection intact.
            stage = "restoring the working model after a load failure"
            var incomplete = sherpa
            incomplete.id = "incomplete-check"
            incomplete.file = "incomplete-check.sherpa"
            incomplete.assets = [tokens]
            incomplete.sha256 = ModelStore.packageDigest([tokens])
            incomplete.bytes = tokens.bytes
            let partial = models.store.fileURL(for: incomplete)
            try fm.createDirectory(at: partial, withIntermediateDirectories: false)
            try clone(file, to: partial.appendingPathComponent(tokens.path))
            try models.store.adoptExisting(incomplete)
            let before = models.store.selection
            guard models.store.isInstalled(incomplete), await models.select(incomplete, allowDownload: false) != nil,
                  models.store.selection == before else { throw failed }
            try await check(sherpa, on: models, using: engine)

            stage = "reverting across engines"
            models.isDictating = { true }
            await models.revert()
            guard models.store.selection == before, models.isLoaded(sherpa) else { throw failed }
            models.isDictating = { false }
            guard models.canRevert, models.revertTarget == phonon else { throw failed }
            await models.revert()
            try await check(phonon, on: models, using: engine)
            await engine.unloadAndWait()

            stage = "reopening the selected model and its revert target"
            let fresh = TranscriptionEngine()
            defer { fresh.unload() }
            let reopened = ModelManager(catalog: catalog, engine: fresh, directory: folder, downloader: Offline())
            await reopened.loadActiveAtLaunch()
            guard reopened.revertTarget == sherpa else { throw failed }
            try await check(phonon, on: reopened, using: fresh)
            await reopened.revert()
            try await check(sherpa, on: reopened, using: fresh)
            if let mlx = rows.dropFirst(3).first {
                stage = "switching into and out of MLX"
                guard await reopened.select(mlx, allowDownload: false) == nil else { throw failed }
                try await check(mlx, on: reopened, using: fresh)
                try await check(mlx, on: reopened, using: fresh)
                try await checkFile(mlx, using: fresh)
                guard fresh.languages == mlx.languages else { throw failed }

                stage = "using an installed fallback without changing an unavailable selection"
                let prior = reopened.store.selection
                await fresh.unloadAndWait()
                var limited = catalog
                limited.models.removeAll { $0.backend == .mlx }
                let reduced = ModelManager(catalog: limited, engine: fresh, directory: folder, downloader: Offline())
                await reduced.loadActiveAtLaunch()
                let expectedFallback = gguf.id == ModelLocator.defaultModelID ? gguf : sherpa
                guard reduced.savedModelUnavailable, reduced.temporaryModel == expectedFallback,
                      reduced.store.selection == prior, !reduced.canRevert else { throw failed }
                try await check(expectedFallback, on: reduced, using: fresh)
                await fresh.unloadAndWait()
                let restored = ModelManager(catalog: catalog, engine: fresh, directory: folder, downloader: Offline())
                await restored.loadActiveAtLaunch()
                guard restored.store.selection == prior, restored.revertTarget == sherpa else { throw failed }
                try await check(mlx, on: restored, using: fresh)
                print("Temporary fallback preserved the saved MLX model and its revert target.")
                await restored.revert()
                try await check(sherpa, on: restored, using: fresh)
            }
            await fresh.unloadAndWait()
            print("Passed \(rows.count) engines, dictation guards, missing and changed files, load rollback, revert and reopen.")
            return 0
        } catch {
            print("Engine check failed while \(stage).")
            return 1
        }
    }
}
