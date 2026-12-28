import CryptoKit
import Foundation
import Testing
@testable import DictationCore

private let weightPath = "voice.mlpackage/Data/com.apple.CoreML/weights/weight.bin"
private let weights = Data("abc".utf8)
private let decoder = Data("123456789".utf8)

private func asset(_ path: String, data: Data = weights) -> ModelAsset {
    let sha = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    return ModelAsset(path: path, url: URL(string: "https://example.invalid/")!.appendingPathComponent(path),
                      sha256: sha, bytes: Int64(data.count))
}

private func package(_ assets: [ModelAsset] = [asset(weightPath), asset("decoder.bin", data: decoder)]) -> CatalogModel {
    CatalogModel(id: "voice", leaderboardId: "org/voice", displayName: "Voice", license: "MIT",
                 languages: ["en"], minEngine: "1", quant: "int8", file: "voice.phonon", revision: "rev",
                 url: URL(string: "https://example.invalid/never-download-this")!,
                 sha256: ModelStore.packageDigest(assets), bytes: assets.reduce(0) { $0 + $1.bytes }, assets: assets)
}

private final class PackageDownloader: ModelDownloading, @unchecked Sendable {
    private let lock = NSLock()
    private var requests: [String] = []
    private var paths: [URL] = []
    private var values: [Double] = []
    var downloads: [String] { lock.withLock { requests } }
    var destinations: [URL] { lock.withLock { paths } }
    var progress: [Double] { lock.withLock { values } }
    func record(_ value: Double) { lock.withLock { values.append(value) } }

    let second: Data
    let afterWrite: @Sendable (URL) throws -> Void

    init(second: Data = decoder, afterWrite: @escaping @Sendable (URL) throws -> Void = { _ in }) {
        self.second = second
        self.afterWrite = afterWrite
    }

    func download(_ url: URL, to destination: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        lock.withLock {
            requests.append(url.lastPathComponent)
            paths.append(destination)
        }
        progress(.nan)
        progress(0.5)
        try (url.lastPathComponent == "weight.bin" ? weights : second).write(to: destination)
        try afterWrite(destination)
        progress(1)
    }
}

@Suite struct ModelPackageStoreTests {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("package-\(UUID().uuidString)")
    let fm = FileManager.default
    let model = package()

    @Test func nestedInstallPersistsVerifiesAndRemoves() async throws {
        defer { try? fm.removeItem(at: dir) }
        // Independently generated SHA-256 of the sorted two-space-delimited checksum list.
        #expect(model.sha256 == "6bf4e5bbac4fa915b64c2fcfc6cf70a5e2b5e0772f7fedeaf166de8caa5e1da3")
        let downloader = PackageDownloader()
        let store = ModelStore(directory: dir, downloader: downloader)
        try await store.install(model) { downloader.record($0) }
        #expect(downloader.progress == [0.125, 0.25, 0.625, 1])
        #expect(store.selection.activeID == nil)
        let root = store.fileURL(for: model)
        #expect(root.hasDirectoryPath)
        #expect(try Data(contentsOf: root.appendingPathComponent(weightPath)) == weights)
        try ModelStore.verify(root, against: model)
        let reopened = ModelStore(directory: dir, downloader: downloader)
        try await reopened.install(model)
        #expect(downloader.downloads == ["weight.bin", "decoder.bin"])
        try reopened.activate(model)
        #expect(throws: ModelStoreError.isActive(model.id)) { try reopened.remove(model) }
        try reopened.restoreSelection(activeID: "original", previousID: model.id)
        try reopened.remove(model)
        #expect(!fm.fileExists(atPath: root.path))
        #expect(store.selection == ModelSelection(activeID: "original"))
    }

    @Test func adoptionPreservesLegacySelectionAndDetectsEveryFileSwap() throws {
        defer { try? fm.removeItem(at: dir) }
        var voice = package([asset("tokens.txt"), asset("model.onnx", data: decoder)])
        voice.file = "voice.sherpa"
        let store = ModelStore(directory: dir, downloader: PackageDownloader())
        try Data(#"{"activeID":"original","previousID":"older"}"#.utf8).write(to: dir.appendingPathComponent("selection.json"))
        let root = store.fileURL(for: voice)
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        let path = root.appendingPathComponent("tokens.txt")
        try weights.write(to: path)
        try decoder.write(to: root.appendingPathComponent("model.onnx"))
        #expect(store.hasUnverifiedFile(voice))
        try store.adoptExisting(voice)
        #expect(store.selection.activeID == "original" && store.selection.previousID == "older")
        #expect(store.isInstalled(voice))
        try Data("xyz".utf8).write(to: path, options: .atomic)
        #expect(!store.isInstalled(voice))
        #expect(throws: ModelStoreError.self) { try store.adoptExisting(voice) }
        #expect(throws: ModelStoreError.changedOnDisk(voice.id)) { try store.remove(voice) }
        #expect(try Data(contentsOf: path) == Data("xyz".utf8))
        try weights.write(to: path, options: .atomic)
        try store.adoptExisting(voice)
        try fm.removeItem(at: root.appendingPathComponent("model.onnx"))
        #expect(!store.isInstalled(voice))
    }

    @Test func failedDownloadsNeverPublishOrSwitch() async throws {
        defer { try? fm.removeItem(at: dir) }
        for downloader in [PackageDownloader(second: Data("123456780".utf8)), PackageDownloader(second: weights),
                           PackageDownloader { if $0.lastPathComponent == "decoder.bin" { throw CancellationError() } }] {
            let store = ModelStore(directory: dir, downloader: downloader)
            try store.restoreSelection(activeID: "working", previousID: "older")
            await #expect(throws: (any Error).self) { try await store.install(model) { downloader.record($0) } }
            #expect(!downloader.progress.contains(1))
            #expect(try fm.contentsOfDirectory(atPath: dir.path) == ["selection.json"])
            #expect(store.selection == ModelSelection(activeID: "working", previousID: "older"))
        }
    }

    @Test func invalidManifestFailsBeforeAnyDownload() async throws {
        defer { try? fm.removeItem(at: dir) }
        let downloader = PackageDownloader()
        let store = ModelStore(directory: dir, downloader: downloader)
        var invalid = ["", "../outside", "/absolute", "a//b", "a/./b", "a/../b", "a\\b", ".secret", "selection.json",
                       "weights.partial", "a\0b"].map { package([asset($0)]) }
        invalid += [package([]), package([asset("a"), asset("a")]), package([asset("A"), asset("a")]),
                    package([asset("D/a"), asset("d/b")]), package([asset("a"), asset("a/b")])]
        for name in ["../voice.phonon", ".phonon", "a/b.phonon", "selection.json", "voice.gguf"] {
            var bad = model
            bad.file = name
            invalid.append(bad)
        }
        var size = model
        size.bytes += 1
        var digest = model
        digest.sha256 = String(repeating: "0", count: 64)
        for bad in invalid + [size, digest] {
            await #expect(throws: ModelStoreError.invalidPackage) { try await store.install(bad) }
            #expect(!store.isInstalled(bad))
            #expect(!store.hasUnverifiedFile(bad))
        }
        #expect(downloader.downloads.isEmpty)
        #expect(try fm.contentsOfDirectory(atPath: dir.path).isEmpty)
    }

    @Test func symlinkedPackageParentOrLeafCannotBeAdoptedOrRemoved() async throws {
        defer { try? fm.removeItem(at: dir) }
        let store = ModelStore(directory: dir, downloader: PackageDownloader())
        try await store.install(model)
        let root = store.fileURL(for: model)
        let moved = dir.appendingPathComponent("elsewhere")
        for path in [root, root.appendingPathComponent("voice.mlpackage/Data"), root.appendingPathComponent(weightPath)] {
            try fm.moveItem(at: path, to: moved)
            try fm.createSymbolicLink(at: path, withDestinationURL: moved)
            #expect(!store.isInstalled(model))
            #expect(throws: ModelStoreError.self) { try store.adoptExisting(model) }
            #expect(throws: ModelStoreError.changedOnDisk(model.id)) { try store.remove(model) }
            #expect(try Data(contentsOf: root.appendingPathComponent(weightPath)) == weights)
            try fm.removeItem(at: path)
            try fm.moveItem(at: moved, to: path)
        }
    }

    @Test func neverOverwritesOrDeletesUnknownItems() async throws {
        defer { try? fm.removeItem(at: dir) }
        let store = ModelStore(directory: dir, downloader: PackageDownloader())
        try await store.install(model)
        let root = store.fileURL(for: model)
        let keep = root.appendingPathComponent("voice.mlpackage/keep.txt")
        try weights.write(to: keep)
        #expect(throws: ModelStoreError.changedOnDisk(model.id)) { try store.remove(model) }
        await #expect(throws: ModelStoreError.unverifiedPackage(model.file)) { try await store.install(model) }
        #expect(try Data(contentsOf: keep) == weights)
        #expect(try Data(contentsOf: root.appendingPathComponent(weightPath)) == weights)
    }

    @Test func damagedLocalPackageExplainsHowToRetryWithoutChangingIt() async throws {
        defer { try? fm.removeItem(at: dir) }
        let downloader = PackageDownloader()
        let store = ModelStore(directory: dir, downloader: downloader)
        try await store.install(model)
        try store.restoreSelection(activeID: "working", previousID: model.id)
        let before = store.selection
        let root = store.fileURL(for: model)
        let weight = root.appendingPathComponent(weightPath)
        let conflict = ModelStoreError.unverifiedPackage(model.file)
        let message = try #require(conflict.errorDescription)
        #expect(message.contains(model.file))
        #expect(message.contains("Models → Show in Finder"))
        #expect(message.contains("Download again"))

        for bytes in [Data("x".utf8), Data("xyz".utf8)] {
            // Truncation and same-size corruption must both point to the existing copy.
            try bytes.write(to: weight, options: .atomic)
            #expect(throws: conflict) { try store.adoptExisting(model) }
            await #expect(throws: conflict) { try await store.install(model) }
            #expect(store.selection == before)
            #expect(try Data(contentsOf: weight) == bytes)
        }
        try fm.removeItem(at: weight)
        await #expect(throws: conflict) { try await store.install(model) }
        #expect(downloader.downloads == ["weight.bin", "decoder.bin"])
        #expect(!fm.fileExists(atPath: weight.path))
        let moved = dir.appendingPathComponent("set-aside")
        try fm.moveItem(at: root, to: moved)
        try await store.install(model)
        #expect(store.isInstalled(model))
        #expect(store.selection.activeID == "working")
        #expect(try Data(contentsOf: moved.appendingPathComponent("decoder.bin")) == decoder)
        #expect(downloader.downloads == ["weight.bin", "decoder.bin", "weight.bin", "decoder.bin"])
    }

    @Test func validCopiedPackageIsAdoptedWithoutADownload() async throws {
        defer { try? fm.removeItem(at: dir) }
        let downloader = PackageDownloader()
        let store = ModelStore(directory: dir, downloader: downloader)
        let root = store.fileURL(for: model)
        let weight = root.appendingPathComponent(weightPath)
        try fm.createDirectory(at: weight.deletingLastPathComponent(), withIntermediateDirectories: true)
        try weights.write(to: weight)
        try decoder.write(to: root.appendingPathComponent("decoder.bin"))
        let before = try #require(VerifiedFile.current(at: weight, sha256: ""))
        try await store.install(model)
        #expect(store.isInstalled(model))
        #expect(VerifiedFile.current(at: weight, sha256: "") == before)
        #expect(downloader.downloads.isEmpty)
    }

    @Test func localFileOrDanglingLinkBlocksTransferWithoutReplacement() async throws {
        defer { try? fm.removeItem(at: dir) }
        let downloader = PackageDownloader()
        let store = ModelStore(directory: dir, downloader: downloader)
        let path = store.fileURL(for: model)
        let conflict = ModelStoreError.unverifiedPackage(model.file)
        try weights.write(to: path)
        await #expect(throws: conflict) { try await store.install(model) }
        #expect(try Data(contentsOf: path) == weights)
        try fm.removeItem(at: path)
        let missing = dir.appendingPathComponent("absent")
        try fm.createSymbolicLink(at: path, withDestinationURL: missing)
        #expect(store.hasUnverifiedFile(model))
        await #expect(throws: conflict) { try await store.install(model) }
        #expect(try fm.destinationOfSymbolicLink(atPath: path.path) == missing.path)
        #expect(downloader.downloads.isEmpty)
    }

    @Test func failedInstallPreservesBothFutureCollisionsAndReplacedDownloads() async throws {
        defer { try? fm.removeItem(at: dir) }
        let flat = package([asset("weight.bin"), asset("decoder.bin", data: decoder)])
        let unrelated = Data("xyz".utf8)
        for replaceEarlier in [false, true] {
            let downloader = PackageDownloader { destination in
                let root = destination.deletingLastPathComponent()
                if replaceEarlier, destination.lastPathComponent == "decoder.bin" {
                    try unrelated.write(to: root.appendingPathComponent("weight.bin"), options: .atomic)
                } else if !replaceEarlier, destination.lastPathComponent == "weight.bin" {
                    try unrelated.write(to: root.appendingPathComponent("decoder.bin"), options: .withoutOverwriting)
                }
            }
            let store = ModelStore(directory: dir, downloader: downloader)
            await #expect(throws: ModelStoreError.packageConflict) { try await store.install(flat) }
            let stage = try #require(downloader.destinations.first).deletingLastPathComponent()
            let name = replaceEarlier ? "weight.bin" : "decoder.bin"
            let keep = stage.appendingPathComponent(name)
            defer {
                try? fm.removeItem(at: keep)
                _ = rmdir(stage.path)
            }
            var relationship: FileManager.URLRelationship = .same
            try fm.getRelationship(&relationship, ofDirectoryAt: dir, toItemAt: stage)
            #expect(relationship == .other)
            #expect(try fm.contentsOfDirectory(atPath: dir.path).isEmpty)
            #expect(try fm.contentsOfDirectory(atPath: stage.path) == [name])
            #expect(try Data(contentsOf: keep) == unrelated)
            #expect(downloader.downloads.count == (replaceEarlier ? 2 : 1))
        }
    }

    @Test func regularFinderMetadataAtEveryDepthSurvivesVerificationAndAllowsRemoval() async throws {
        defer { try? fm.removeItem(at: dir) }
        let downloader = PackageDownloader()
        let store = ModelStore(directory: dir, downloader: downloader)
        try await store.install(model)
        let root = store.fileURL(for: model)
        var parent = root
        for part in weightPath.components(separatedBy: "/") {
            try weights.write(to: parent.appendingPathComponent(".DS_Store"))
            #expect(try !ModelStore.packageContents(at: parent).contains(".DS_Store"))
            parent = parent.appendingPathComponent(part)
        }
        #expect(store.isInstalled(model))
        try ModelStore.verify(root, against: model)
        try store.adoptExisting(model)
        try await store.install(model)
        #expect(downloader.downloads == ["weight.bin", "decoder.bin"])
        try store.remove(model)
        #expect(!fm.fileExists(atPath: root.path))
    }

    @Test func metadataNameCannotHideALinkOrDirectory() async throws {
        defer { try? fm.removeItem(at: dir) }
        let store = ModelStore(directory: dir, downloader: PackageDownloader())
        try await store.install(model)
        let root = store.fileURL(for: model)
        let parent = root.appendingPathComponent("voice.mlpackage/Data")
        let hidden = parent.appendingPathComponent(".DS_Store")
        let original = dir.appendingPathComponent("personal")
        try decoder.write(to: original)
        for link in [true, false] {
            if link {
                try fm.createSymbolicLink(at: hidden, withDestinationURL: original)
            } else {
                try fm.createDirectory(at: hidden, withIntermediateDirectories: false)
            }
            #expect(throws: ModelStoreError.packageConflict) { try ModelStore.packageContents(at: parent) }
            #expect(!store.isInstalled(model))
            #expect(throws: ModelStoreError.unverifiedPackage(model.file)) { try store.adoptExisting(model) }
            #expect(throws: ModelStoreError.changedOnDisk(model.id)) { try store.remove(model) }
            #expect(try Data(contentsOf: original) == decoder)
            #expect(try Data(contentsOf: root.appendingPathComponent(weightPath)) == weights)
            try fm.removeItem(at: hidden)
        }
    }

    @Test func installDoesNotReplaceAFolderThatArrivesDuringDownload() async throws {
        defer { try? fm.removeItem(at: dir) }
        let final = dir.appendingPathComponent(model.file)
        let marker = final.appendingPathComponent("personal.txt")
        let downloader = PackageDownloader { path in
            if path.lastPathComponent == "decoder.bin" {
                try FileManager.default.createDirectory(at: final, withIntermediateDirectories: false)
                try weights.write(to: marker)
            }
        }
        let store = ModelStore(directory: dir, downloader: downloader)
        await #expect(throws: ModelStoreError.unverifiedPackage(model.file)) { try await store.install(model) }
        #expect(try Data(contentsOf: marker) == weights)
        #expect(try fm.contentsOfDirectory(atPath: dir.path) == [model.file])
        #expect(store.selection == ModelSelection())
    }

    @Test func cannotRedirectTheStoreOrStagingDirectoryThroughALink() async throws {
        defer { try? fm.removeItem(at: dir) }
        try fm.createDirectory(at: dir, withIntermediateDirectories: false)
        let link = dir.appendingPathComponent("link")
        try fm.createSymbolicLink(at: link, withDestinationURL: dir)
        let redirected = ModelStore(directory: link, downloader: PackageDownloader())
        await #expect(throws: ModelStoreError.packageConflict) { try await redirected.install(model) }
        #expect(throws: ModelStoreError.packageConflict) { try redirected.remove(model) }
        #expect(try fm.contentsOfDirectory(atPath: dir.path) == ["link"])

        let elsewhere = dir.appendingPathComponent("elsewhere")
        let downloader = PackageDownloader { path in
            guard path.lastPathComponent == "weight.bin" else { return }
            let parent = path.deletingLastPathComponent()
            try FileManager.default.moveItem(at: parent, to: elsewhere)
            try FileManager.default.createSymbolicLink(at: parent, withDestinationURL: elsewhere)
        }
        let store = ModelStore(directory: dir, downloader: downloader)
        let shared = package([asset("subdir/weight.bin"), asset("subdir/decoder.bin", data: decoder)])
        await #expect(throws: ModelStoreError.packageConflict) { try await store.install(shared) }
        #expect(downloader.downloads == ["weight.bin"])
        #expect(try fm.contentsOfDirectory(atPath: elsewhere.path) == ["weight.bin"])
        #expect(try Data(contentsOf: elsewhere.appendingPathComponent("weight.bin")) == weights)
    }
}
