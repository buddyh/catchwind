import CryptoKit
import Foundation
import Testing
@testable import DictationCore

/// Writes fixed bytes, or fails partway after writing some of them.
struct FakeDownloader: ModelDownloading {
    var payload: Data
    var failAfterWriting = false

    struct Interrupted: Error {}

    func download(_ url: URL, to destination: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        if failAfterWriting {
            try payload.prefix(payload.count / 2).write(to: destination)
            throw Interrupted()
        }
        try payload.write(to: destination)
        progress(1)
    }
}

private func model(_ id: String, payload: Data, sha: String? = nil) -> CatalogModel {
    let hex = sha ?? SHA256.hash(data: payload).map { String(format: "%02x", $0) }.joined()
    return CatalogModel(id: id, leaderboardId: "org/\(id)", displayName: id, license: "Apache-2.0",
                        languages: ["en"], minEngine: "0.6.0", quant: "Q8_0", file: "\(id).gguf",
                        revision: "abc", url: URL(string: "https://example.invalid/\(id).gguf")!,
                        sha256: hex, bytes: Int64(payload.count))
}

private func tempDir() -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("modelstore-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

@Suite struct ModelStoreTests {
    let good = Data("model-a-weights".utf8)
    let other = Data("model-b-weights".utf8)

    @Test func installVerifiesThenActivates() async throws {
        let dir = tempDir()
        let a = model("a", payload: good)
        let store = ModelStore(directory: dir, downloader: FakeDownloader(payload: good))
        try await store.install(a)
        #expect(store.isInstalled(a))
        try store.activate(a)
        #expect(store.selection.activeID == "a")
        #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("a.gguf.partial").path))
    }

    @Test func wrongChecksumLeavesActiveModelUntouched() async throws {
        let dir = tempDir()
        let a = model("a", payload: good)
        try await ModelStore(directory: dir, downloader: FakeDownloader(payload: good)).install(a)
        let store = ModelStore(directory: dir, downloader: FakeDownloader(payload: other))
        try store.activate(a)

        // Same size, different bytes: passes the size check, fails the hash.
        let b = model("b", payload: other, sha: String(repeating: "0", count: 64))
        await #expect(throws: ModelStoreError.self) { try await store.install(b) }

        #expect(store.selection.activeID == "a")
        #expect(!store.isInstalled(b))
        #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("b.gguf").path))
        #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("b.gguf.partial").path))
    }

    @Test func interruptedDownloadInstallsNothing() async throws {
        let dir = tempDir()
        let b = model("b", payload: other)
        let store = ModelStore(directory: dir, downloader: FakeDownloader(payload: other, failAfterWriting: true))
        await #expect(throws: FakeDownloader.Interrupted.self) { try await store.install(b) }
        #expect(!store.isInstalled(b))
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { $0.hasPrefix("b.gguf") }
        #expect(leftovers.isEmpty)
    }

    @Test func ggufCollisionInDisposableSameVolumeStorageIsLeftAlone() async throws {
        actor Collision: ModelDownloading {
            var attempted: URL?
            func download(_ url: URL, to destination: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
                attempted = destination
                // A different writer got here before the network transfer could move its file.
                try Data("keep me".utf8).write(to: destination, options: .withoutOverwriting)
                throw URLError(.cannotCreateFile)
            }
        }
        let dir = tempDir()
        let fm = FileManager.default
        defer { try? fm.removeItem(at: dir) }
        let downloader = Collision()
        let store = ModelStore(directory: dir, downloader: downloader)
        let row = model("collision", payload: good)
        await #expect(throws: URLError.self) { try await store.install(row) }
        let attempted = await downloader.attempted
        let file = try #require(attempted)
        defer {
            try? fm.removeItem(at: file)
            _ = rmdir(file.deletingLastPathComponent().path)
        }
        var relationship: FileManager.URLRelationship = .same
        try fm.getRelationship(&relationship, ofDirectoryAt: dir, toItemAt: file)
        #expect(relationship == .other)
        let attributes = try fm.attributesOfItem(atPath: dir.path)
        let volume = try #require(attributes[.systemNumber] as? NSNumber)
        #expect(try fm.attributesOfItem(atPath: file.path)[.systemNumber] as? NSNumber == volume)
        #expect(try Data(contentsOf: file) == Data("keep me".utf8))
        #expect(try fm.contentsOfDirectory(atPath: dir.path).isEmpty)
    }

    @Test func activateRecordsPreviousForRevert() async throws {
        let dir = tempDir()
        let a = model("a", payload: good)
        let b = model("b", payload: other)
        try await ModelStore(directory: dir, downloader: FakeDownloader(payload: good)).install(a)
        let store = ModelStore(directory: dir, downloader: FakeDownloader(payload: other))
        try await store.install(b)
        try store.activate(a)
        try store.activate(b)
        #expect(store.selection.activeID == "b")
        #expect(store.selection.previousID == "a")
        #expect(store.selection.verified.mapValues(\.sha256) == ["a": a.sha256, "b": b.sha256])
        #expect(try store.revert() == "a")
        #expect(store.selection.activeID == "a")
        #expect(store.selection.previousID == "b")
    }

    @Test func activatingUninstalledModelFails() {
        let store = ModelStore(directory: tempDir(), downloader: FakeDownloader(payload: good))
        #expect(throws: ModelStoreError.notInstalled("a")) { try store.activate(model("a", payload: good)) }
    }

    @Test func revertWithoutPreviousFails() {
        let store = ModelStore(directory: tempDir(), downloader: FakeDownloader(payload: good))
        #expect(throws: ModelStoreError.nothingToRevert) { try store.revert() }
    }

    @Test func adoptExistingRejectsTamperedFile() throws {
        let dir = tempDir()
        let a = model("a", payload: good)
        try Data("model-a-weightz".utf8).write(to: dir.appendingPathComponent("a.gguf"))
        let store = ModelStore(directory: dir, downloader: FakeDownloader(payload: good))
        #expect(throws: ModelStoreError.self) { try store.adoptExisting(a) }
        #expect(!store.isInstalled(a))
    }

    @Test func fileSwappedAfterInstallIsNotInstalled() async throws {
        let dir = tempDir()
        let a = model("a", payload: good)
        let store = ModelStore(directory: dir, downloader: FakeDownloader(payload: good))
        try await store.install(a)
        try store.activate(a)
        // Same size, different bytes, written by hand after install.
        try Data("model-a-weightZ".utf8).write(to: store.fileURL(for: a))
        #expect(!store.isInstalled(a))
        #expect(store.hasUnverifiedFile(a))
        #expect(throws: ModelStoreError.notInstalled("a")) { try store.activate(a) }
        #expect(throws: ModelStoreError.self) { try store.adoptExisting(a) }
    }

    @Test func reverifyingAnUnchangedCopyRestoresIt() async throws {
        let dir = tempDir()
        let a = model("a", payload: good)
        let store = ModelStore(directory: dir, downloader: FakeDownloader(payload: good))
        try good.write(to: store.fileURL(for: a)) // copied in by hand
        #expect(store.hasUnverifiedFile(a))
        try store.adoptExisting(a)
        #expect(store.isInstalled(a))
    }

    @Test func sizeMismatchInstallsNothing() async throws {
        let dir = tempDir()
        var b = model("b", payload: other)
        b.bytes += 1
        let store = ModelStore(directory: dir, downloader: FakeDownloader(payload: other))
        await #expect(throws: ModelStoreError.sizeMismatch(expected: b.bytes, actual: b.bytes - 1)) { try await store.install(b) }
        #expect(!FileManager.default.fileExists(atPath: store.fileURL(for: b).path))
    }

    @Test func installingCannotEraseAnotherDownloadOrAFolder() async throws {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = ModelStore(directory: dir, downloader: FakeDownloader(payload: good))
        let modelA = model("a", payload: good)
        let oldPartial = dir.appendingPathComponent("a.gguf.partial")
        try FileManager.default.createDirectory(at: oldPartial, withIntermediateDirectories: false)
        let existing = oldPartial.appendingPathComponent("keep")
        try other.write(to: existing)
        try await store.install(modelA)
        #expect(try Data(contentsOf: existing) == other)
        let modelB = model("b", payload: good)
        let target = store.fileURL(for: modelB)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: false)
        let important = target.appendingPathComponent("keep")
        try other.write(to: important)
        await #expect(throws: ModelStoreError.packageConflict) { try await store.install(modelB) }
        #expect(try Data(contentsOf: important) == other)
    }

    @Test func streamedDigestCoversChunkBoundaries() throws {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("weights")
        for size in [0, 4 << 20, (8 << 20) + 7] {
            let bytes = Data(repeating: 0x5a, count: size)
            try bytes.write(to: file)
            let expected = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
            #expect(try ModelStore.sha256Hex(of: file) == expected)
        }
    }

    @Test func installReplacesAnUnverifiedFile() async throws {
        let dir = tempDir()
        let a = model("a", payload: good)
        let store = ModelStore(directory: dir, downloader: FakeDownloader(payload: good))
        try Data("truncated".utf8).write(to: store.fileURL(for: a))
        try await store.install(a)
        #expect(store.isInstalled(a))
        #expect(try Data(contentsOf: store.fileURL(for: a)) == good)
    }

    @Test func selectionWithoutVerifiedKeyKeepsActiveModel() throws {
        let dir = tempDir()
        try Data(#"{"activeID":"a","previousID":"b"}"#.utf8).write(to: dir.appendingPathComponent("selection.json"))
        let store = ModelStore(directory: dir, downloader: FakeDownloader(payload: good))
        #expect(store.selection.activeID == "a")
        #expect(store.selection.previousID == "b")
        #expect(store.selection.verified.isEmpty)
    }

    @Test func unreadableSelectionIsKeptAside() throws {
        let dir = tempDir()
        try Data("not json".utf8).write(to: dir.appendingPathComponent("selection.json"))
        let store = ModelStore(directory: dir, downloader: FakeDownloader(payload: good))
        #expect(store.selection == ModelSelection())
        #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("selection.json.unreadable").path))
    }

    @Test func restoreSelectionKeepsVerifiedList() async throws {
        let dir = tempDir()
        let a = model("a", payload: good)
        let store = ModelStore(directory: dir, downloader: FakeDownloader(payload: good))
        try await store.install(a)
        try store.activate(a)
        try store.restoreSelection(activeID: nil, previousID: nil)
        #expect(store.selection.activeID == nil)
        #expect(store.isInstalled(a))
    }

    @Test func removeDeletesFileAndRecord() async throws {
        let dir = tempDir()
        let a = model("a", payload: good)
        let b = model("b", payload: other)
        let store = ModelStore(directory: dir, downloader: FakeDownloader(payload: good))
        try await store.install(a)
        try await ModelStore(directory: dir, downloader: FakeDownloader(payload: other)).install(b)
        try store.activate(b)
        try store.remove(a)
        #expect(!store.isInstalled(a))
        #expect(store.selection.verified["a"] == nil)
        #expect(!FileManager.default.fileExists(atPath: store.fileURL(for: a).path))
        #expect(store.isInstalled(b))
        #expect(store.selection.activeID == "b")
    }

    @Test func removeRefusesTheActiveModel() async throws {
        let dir = tempDir()
        let a = model("a", payload: good)
        let store = ModelStore(directory: dir, downloader: FakeDownloader(payload: good))
        try await store.install(a)
        try store.activate(a)
        #expect(throws: ModelStoreError.isActive("a")) { try store.remove(a) }
        #expect(store.isInstalled(a))
        #expect(FileManager.default.fileExists(atPath: store.fileURL(for: a).path))
    }

    @Test func removingThePreviousModelClearsRevert() async throws {
        let dir = tempDir()
        let a = model("a", payload: good)
        let b = model("b", payload: other)
        let store = ModelStore(directory: dir, downloader: FakeDownloader(payload: good))
        try await store.install(a)
        try await ModelStore(directory: dir, downloader: FakeDownloader(payload: other)).install(b)
        try store.activate(a)
        try store.activate(b)
        #expect(store.selection.previousID == "a")
        try store.remove(a)
        #expect(store.selection.previousID == nil)
        #expect(throws: ModelStoreError.nothingToRevert) { try store.revert() }
    }

    @Test func removeRefusesAnUnverifiedFile() throws {
        let dir = tempDir()
        let a = model("a", payload: good)
        let store = ModelStore(directory: dir, downloader: FakeDownloader(payload: good))
        try good.write(to: store.fileURL(for: a))
        #expect(store.hasUnverifiedFile(a))
        #expect(throws: ModelStoreError.changedOnDisk("a")) { try store.remove(a) }
        #expect(FileManager.default.fileExists(atPath: store.fileURL(for: a).path))
    }

    @Test func removeRefusesAFolderSwappedInForTheModel() async throws {
        let dir = tempDir()
        let a = model("a", payload: good)
        let store = ModelStore(directory: dir, downloader: FakeDownloader(payload: good))
        try await store.install(a)
        let url = store.fileURL(for: a)
        try FileManager.default.removeItem(at: url)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        let keep = url.appendingPathComponent("unrelated.txt")
        try Data("keep me".utf8).write(to: keep)
        #expect(throws: ModelStoreError.changedOnDisk("a")) { try store.remove(a) }
        #expect(FileManager.default.fileExists(atPath: keep.path))
    }

    @Test func removeRefusesAFileReplacedSinceVerification() async throws {
        let dir = tempDir()
        let a = model("a", payload: good)
        let store = ModelStore(directory: dir, downloader: FakeDownloader(payload: good))
        try await store.install(a)
        let url = store.fileURL(for: a)
        try FileManager.default.removeItem(at: url)
        try Data("someone else's file".utf8).write(to: url)
        #expect(throws: ModelStoreError.changedOnDisk("a")) { try store.remove(a) }
        #expect(FileManager.default.fileExists(atPath: url.path))
    }

    @Test func removeOfMissingModelIsHarmless() throws {
        let store = ModelStore(directory: tempDir(), downloader: FakeDownloader(payload: good))
        try store.remove(model("a", payload: good))
        #expect(store.selection == ModelSelection())
    }

    @Test func bundledCatalogDecodes() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("data/runtime-catalog.json")
        let catalog = try RuntimeCatalog.decode(Data(contentsOf: url))
        #expect(catalog.model(id: "cohere-transcribe-2.0-nano")?.bytes == 527_797_280)
        #expect(catalog.models.allSatisfy { $0.sha256.count == 64 })
    }
}

@Suite struct ModelStoreRemoveLinkTests {
    @Test func removeRefusesASymlink() async throws {
        let payload = Data("model-a-weights".utf8)
        let hex = SHA256.hash(data: payload).map { String(format: "%02x", $0) }.joined()
        let a = CatalogModel(id: "a", leaderboardId: "org/a", displayName: "a", license: "MIT", languages: ["en"],
                             minEngine: "0.6.0", quant: "Q8_0", file: "a.gguf", revision: "abc",
                             url: URL(string: "https://example.invalid/a.gguf")!, sha256: hex, bytes: Int64(payload.count))
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("modelstore-link-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let store = ModelStore(directory: dir, downloader: FakeDownloader(payload: payload))
        try await store.install(a)
        let url = store.fileURL(for: a)
        let target = dir.appendingPathComponent("elsewhere.gguf")
        try FileManager.default.moveItem(at: url, to: target)
        try FileManager.default.createSymbolicLink(at: url, withDestinationURL: target)
        #expect(throws: ModelStoreError.changedOnDisk("a")) { try store.remove(a) }
        #expect(FileManager.default.fileExists(atPath: target.path))
    }
}
