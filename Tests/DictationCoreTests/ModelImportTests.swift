import Foundation
import Testing
@testable import DictationCore

@Suite struct ModelImportTests {
    private let bytes = Data(("GGUF" + String(repeating: "-", count: 32)).utf8)
    private let base = RuntimeCatalog(schema: 1, engine: "transcribe.cpp", engineVersion: "0.6.0", models: [])

    private func fixture(_ run: (ModelStore, URL) async throws -> Void) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ModelStore(directory: root.appendingPathComponent("Models"), downloader: FakeDownloader(payload: bytes))
        let original = root.appendingPathComponent("Tiny.GGUF")
        try bytes.write(to: original)
        try await run(store, original)
    }

    @Test func privateCopySurvivesRestartSwitchRevertAndDelete() async throws {
        try await fixture { store, url in
            let a = try store.importModel(from: url, catalog: base) { staged in
                #expect(staged != url)
                let stagedBytes = try Data(contentsOf: staged)
                #expect(stagedBytes == bytes)
                return ["en"]
            }
            #expect(a.isLocal && a.displayName == "Tiny" && a.languages == ["en"])
            #expect(store.selection.activeID == nil)
            try store.activate(a)
            let reopened = ModelStore(directory: store.directory, downloader: FakeDownloader(payload: bytes))
            let catalog = reopened.includingImports(base)
            #expect(catalog.models == [a])
            let duplicate = try reopened.importModel(from: url, catalog: catalog) { _ in
                Issue.record("a verified file shouldn't be probed again")
                return []
            }
            #expect(duplicate == a)
            let other = url.deletingLastPathComponent().appendingPathComponent("Other.gguf")
            try (bytes + Data([1])).write(to: other)
            let b = try reopened.importModel(from: other, catalog: catalog) { _ in ["en", "fr"] }
            #expect(reopened.selection.activeID == a.id)
            try reopened.activate(b)
            #expect(throws: ModelStoreError.isActive(b.id)) { try reopened.remove(b) }
            #expect(try reopened.revert() == a.id)
            try reopened.remove(b)
            #expect(reopened.includingImports(base).models == [a])
            #expect(try Data(contentsOf: url) == bytes)
            #expect(FileManager.default.fileExists(atPath: other.path))
            #expect(reopened.selection.previousID == nil)
        }
    }

    @Test func adoptionRequiresAnIndependentOriginal() async throws {
        try await fixture { store, url in
            let file = store.directory.appendingPathComponent("local-\(try ModelStore.sha256Hex(of: url)).gguf")
            try bytes.write(to: file)
            #expect(throws: ModelImportError.managedSource) {
                _ = try store.importModel(from: file, catalog: base) { _ in ["en"] }
            }
            #expect(store.selection.imports.isEmpty)
            #expect(try Data(contentsOf: file) == bytes)
            let copy = try store.importModel(from: url, catalog: base) { _ in ["en"] }
            #expect(throws: ModelImportError.managedSource) {
                _ = try store.importModel(from: file, catalog: store.includingImports(base)) { _ in [] }
            }
            try store.remove(copy)
            #expect(try Data(contentsOf: url) == bytes)
        }
    }

    @Test func failedReceiptRollsBackOnlyNewFiles() async throws {
        try await fixture { store, url in
            let fm = FileManager.default
            let state = store.directory.appendingPathComponent("selection.json")
            try fm.createDirectory(at: state, withIntermediateDirectories: true)
            try bytes.write(to: state.appendingPathComponent("block"))
            let file = store.directory.appendingPathComponent("local-\(try ModelStore.sha256Hex(of: url)).gguf")
            for alreadyThere in [false, true] {
                if alreadyThere { try bytes.write(to: file) }
                #expect(throws: (any Error).self) {
                    _ = try store.importModel(from: url, catalog: base) { _ in ["en"] }
                }
                #expect(fm.fileExists(atPath: file.path) == alreadyThere)
                if alreadyThere { #expect(try Data(contentsOf: file) == bytes) }
                #expect(try Data(contentsOf: url) == bytes)
                #expect(store.selection.imports.isEmpty)
            }
        }
    }

    @Test func rejectedOrChangedCopyLeavesNoReceipt() async throws {
        try await fixture { store, url in
            var staging: URL?
            #expect(throws: ModelImportError.failedProbe) {
                _ = try store.importModel(from: url, catalog: base) { file in
                    staging = file.deletingLastPathComponent()
                    throw ModelImportError.failedProbe
                }
            }
            let temporary = try #require(staging)
            #expect(!temporary.path.hasPrefix(store.directory.path + "/"))
            #expect(!FileManager.default.fileExists(atPath: temporary.path))
            #expect(throws: ModelImportError.conflict) {
                _ = try store.importModel(from: url, catalog: base) { file in
                    try Data([1]).write(to: file, options: .atomic)
                    return []
                }
            }
            let link = url.deletingLastPathComponent().appendingPathComponent("shortcut.gguf")
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: url)
            #expect(throws: ModelImportError.notGGUF) {
                _ = try store.importModel(from: link, catalog: base) { _ in [] }
            }
            try Data(repeating: 0, count: 42).write(to: url)
            #expect(throws: ModelImportError.notGGUF) {
                _ = try store.importModel(from: url, catalog: base) { _ in [] }
            }
            #expect(try FileManager.default.contentsOfDirectory(atPath: store.directory.path).isEmpty)
            #expect(store.selection == ModelSelection())
        }
    }

    @Test func unavailableImportNeverDownloadsOrOverwritesAReplacement() async throws {
        try await fixture { store, url in
            let a = try store.importModel(from: url, catalog: base) { _ in [] }
            let copy = store.fileURL(for: a)
            let changed = Data("keep me".utf8)
            try changed.write(to: copy, options: .atomic)
            #expect(!store.isInstalled(a))
            await #expect(throws: ModelImportError.missing) { try await store.install(a) }
            #expect(throws: ModelImportError.conflict) {
                _ = try store.importModel(from: url, catalog: base) { _ in [] }
            }
            #expect(throws: ModelStoreError.changedOnDisk(a.id)) { try store.remove(a) }
            #expect(try Data(contentsOf: copy) == changed)
            try FileManager.default.removeItem(at: copy)
            let restored = try store.importModel(from: url, catalog: store.includingImports(base)) { _ in [] }
            #expect(a == restored && store.isInstalled(a))
            #expect(store.selection.imports.count == 1)
        }
    }

    @Test func pinnedBytesKeepTheirCatalogIdentity() async throws {
        try await fixture { store, url in
            var catalog = base
            let known = CatalogModel(id: "pinned", leaderboardId: "test/pinned", displayName: "Test",
                                     license: "MIT", languages: ["en"], minEngine: "0.6.0", quant: "Q8",
                                     file: "pinned.gguf", revision: "a", url: URL(string: "https://example.org")!,
                                     sha256: try ModelStore.sha256Hex(of: url), bytes: Int64(bytes.count))
            catalog.models.append(known)
            let added = try store.importModel(from: url, catalog: catalog) { _ in ["en"] }
            #expect(added == known && store.isInstalled(known))
            #expect(store.selection.imports.isEmpty)
            #expect(store.includingImports(catalog) == catalog)
        }
    }
}
