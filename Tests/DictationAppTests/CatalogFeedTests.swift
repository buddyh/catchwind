import CryptoKit
import Foundation
import Testing
@testable import DictationCore
@testable import DictationRadar

private let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent()

/// Replay the actual signed response without contacting the live feed.
private final class CatalogReplay: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        guard let url = request.url, url.absoluteString == "https://example.test/radar/catalog-v1.json",
              let body = try? Data(contentsOf: root.appendingPathComponent("radar/catalog-v1.json")),
              let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }
}

@MainActor @Suite struct CatalogFeedTests {
    private let key = Curve25519.Signing.PrivateKey()
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let newID = "qwen3-asr-0.6b-gguf-q8_0"
    private var feed: CatalogFeed {
        CatalogFeed(cache: folder.appendingPathComponent("catalog.json"), publicKey: key.publicKey.rawRepresentation)
    }

    private func catalog() throws -> RuntimeCatalog {
        try RuntimeCatalog.decode(Data(contentsOf: root.appendingPathComponent("data/runtime-catalog.json")))
    }

    private func signed(_ models: [CatalogModel], sequence: Int = 1) throws -> Data {
        let payload = try JSONEncoder().encode(CatalogUpdate(schema: 1, sequence: sequence, models: models))
        return try JSONEncoder().encode(["payload": payload, "signature": key.signature(for: payload)])
    }

    @Test func separateFeedExtendsLivePickerAndRestoresOffline() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let bundled = try catalog()
        let manager = ModelManager(catalog: bundled.availableOnThisMac(), engine: TranscriptionEngine(),
                                   directory: folder.appendingPathComponent("Models"))
        let remote = CatalogFeed(cache: feed.cache, publicKey: CatalogFeed.live.publicKey)
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [CatalogReplay.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let url = try #require(URL(string: "https://example.test/radar/v1.json"))
        let before = manager.catalog
        let selection = manager.store.selection
        let refreshed = try await remote.refresh(beside: url, bundled: bundled, session: session)
        manager.extendCatalog(refreshed)
        let change = try #require(remote.cached(for: bundled))
        let source = try Data(contentsOf: root.appendingPathComponent("data/catalog-additions.json"))
        let readable = try JSONDecoder().decode(CatalogUpdate.self, from: source)
        #expect(change.models == readable.models && change.sequence == readable.sequence && change.schema == readable.schema)
        #expect(before.model(id: newID) == nil)
        let gguf = try #require(manager.catalog.model(id: newID))
        #expect(gguf.backend == .transcribe)
        #expect(manager.store.selection == selection)
        #expect(!manager.store.isInstalled(gguf))
        #expect(change.applying(to: bundled) == manager.catalog)
        manager.extendCatalog(before)
        #expect(manager.catalog == refreshed)
        var board = try RadarManifest.decode(Data(contentsOf: root.appendingPathComponent("Tests/DictationCoreTests/Fixtures/radar-v1.json")))
        let linked = board.linkingPackages(from: refreshed, bundled: bundled)
        for id in ["odesa-1-mini", "musci-asr-qwen-1019"] {
            let package = try #require(change.models.first { $0.id == id })
            #expect(package.backend == .mlx)
            #expect(bundled.model(id: id) == nil)
            #expect(!package.canRun(ggufVersion: bundled.engineVersion, physicalMemory: 8 << 30))
            if package.canRun(ggufVersion: bundled.engineVersion) {
                #expect(manager.catalog.model(id: id) == package)
                #expect(linked.entry(runtimeID: id)?.leaderboardId == package.leaderboardId)
            } else {
                #expect(manager.catalog.model(id: id) == nil)
            }
        }
        let i = try #require(board.models.firstIndex { $0.leaderboardId == gguf.leaderboardId })
        var withoutMLX = refreshed
        withoutMLX.models.removeAll { $0.backend == .mlx }
        let primary = try #require(bundled.model(id: "qwen3-asr-0.6b"))
        board.models[i].runtime = primary
        #expect(board.linkingPackages(from: withoutMLX, bundled: bundled).models[i].runtime == gguf)
        board.models[i].runtime?.revision = "unknown"
        #expect(board.linkingPackages(from: withoutMLX, bundled: bundled).models[i].runtime == nil)
        board.models[i].runtime = nil
        #expect(board.addingVariants(from: refreshed).entry(runtimeID: newID)?.rank == board.models[i].rank)
        let visible = AppModelBinder.leaderboardRows(entries: board.linkingPackages(from: refreshed).models,
                                                      active: nil, catalog: refreshed, installedIDs: [newID])
        #expect(visible.filter { $0.id == newID }.count == 1)
        board.models.append(board.models[i])
        #expect(board.addingVariants(from: refreshed).entry(runtimeID: newID) == nil)
    }

    @Test func aLanguageCanUseAnAlternatePackageOnTheSameScoreRow() throws {
        var bundled = try catalog()
        let board = try RadarManifest.decode(Data(contentsOf: root.appendingPathComponent("Tests/DictationCoreTests/Fixtures/radar-v1.json")))
        let row = try #require(board.entry(runtimeID: "cohere-transcribe-2.0-nano"))
        var alternate = try #require(row.runtime)
        alternate.id = "alternate"
        alternate.file = "alternate.gguf"
        alternate.languages = ["sv"]
        bundled.models.append(alternate)
        let rows = AppModelBinder.leaderboardRows(entries: [row], active: nil, catalog: bundled, language: "sv")
        #expect(rows.map(\.id) == [alternate.id])
    }

    @Test func rejectedAndOlderResponsesKeepTheLastVerifiedCatalog() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let original = try catalog()
        var heldOut = original
        let a = heldOut.models.removeFirst()
        let b = heldOut.models.removeFirst()
        let first = try signed([a])
        _ = try feed.accept(first, bundled: heldOut)
        let second = try signed([a, b], sequence: 2)
        _ = try feed.accept(second, bundled: heldOut)
        var tampered = try JSONDecoder().decode([String: Data].self, from: second)
        tampered["payload"] = Data("{}".utf8)
        for body in [first, try signed([a], sequence: 3), try signed([b], sequence: 2),
                     try JSONEncoder().encode(tampered), Data(count: CatalogUpdate.maximumBytes + 1)] {
            #expect(throws: (any Error).self) { try feed.accept(body, bundled: heldOut) }
            #expect(try Data(contentsOf: feed.cache) == second)
        }
        let other = CatalogFeed(cache: feed.cache, publicKey: Curve25519.Signing.PrivateKey().publicKey.rawRepresentation)
        #expect(other.cached(for: heldOut) == nil)
        try Data("invalid".utf8).write(to: feed.cache)
        #expect(feed.cached(for: heldOut) == nil)
    }

    @Test func verifiedModelsSurviveCacheLossAndRejectStaleResponses() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        var bundled = try catalog()
        let mlx = try #require(bundled.model(id: "aispeech-asr-1206"))
        bundled.models.removeAll { $0.id == mlx.id }
        // Use a second compatible layout as the bundled template.
        var template = mlx
        template.id = "another-checkpoint"
        template.file = "another-checkpoint.mlx"
        bundled.models.append(template)
        let current = try signed([mlx], sequence: 2)
        let stale = try signed([], sequence: 1)
        let live = feed
        _ = try live.accept(current, bundled: bundled)
        let reader = live
        try FileManager.default.removeItem(at: live.cache)
        #expect(reader.cached(for: bundled)?.models == [mlx])
        #expect(throws: ModelStoreError.invalidPackage) { try live.accept(stale, bundled: bundled) }
        #expect(!FileManager.default.fileExists(atPath: live.cache.path))
        try Data("broken".utf8).write(to: live.cache)
        #expect(reader.cached(for: bundled)?.sequence == 2)
        _ = try live.accept(current, bundled: bundled)
        #expect(feed.cached(for: bundled)?.models == [mlx])
    }

    @Test func signedRecordsCannotReplaceFilesOrAddUnrecognizedLayouts() throws {
        let bundled = try catalog()
        var good = bundled.models[0]
        good.id = "new"
        good.file = "new.gguf"
        func reject(_ mutate: (inout CatalogModel) -> Void) throws {
            var item = good
            mutate(&item)
            let body = try signed([item])
            #expect(throws: ModelStoreError.invalidPackage) {
                try CatalogUpdate.verified(body, publicKey: feed.publicKey, bundled: bundled)
            }
        }
        try reject { $0.id = bundled.models[0].id.uppercased() }
        try reject { $0.file = bundled.models[0].file.uppercased() }
        try reject { $0.file = "../wrong.gguf" }
        try reject { $0.id = "local-alias" }
        try reject { $0.license = "CC-BY-NC-4.0" }
        try reject { $0.revision = String(repeating: "0", count: 40) }
        try reject { $0.url = URL(string: "https://example.org/model.gguf")! }
        try reject { $0.sha256 = "missing" }
        try reject { $0.languages = [] }
        try reject { $0.file = "unknown.so" }
        try reject { $0.file = "new.GGUF" }
        try reject {
            $0 = bundled.model(id: "speedasr-v1-65m")!
            $0.id = "different"
            $0.file = "different.sherpa"
            $0.assets!.removeLast()
            $0.bytes = $0.assets!.reduce(0) { $0 + $1.bytes }
            $0.sha256 = ModelStore.packageDigest($0.assets!)
        }
        try reject {
            $0 = bundled.model(id: "rumble-2-flash")!
            $0.id = "english-rumble"
            $0.file = "english-rumble.sherpa"
            $0.languages = ["en"]
        }
        good.minEngine = "999.0.0"
        let update = try CatalogUpdate.verified(signed([good]), publicKey: feed.publicKey, bundled: bundled)
        #expect(update.applying(to: bundled).model(id: good.id) == nil)
    }

    @Test func existingLayoutsCanAdmitNewCheckpointsWithoutNamesInCode() throws {
        let bundled = try catalog()
        var variants = bundled.models.filter { $0.assets != nil }
        for i in variants.indices {
            variants[i].id = "replay-" + variants[i].id
            variants[i].file = "replay-" + variants[i].file
        }
        var generic = try #require(bundled.model(id: "speedasr-v1-65m"))
        generic.id = "another-transducer"
        generic.file = "another.sherpa"
        generic.assets = generic.assets?.map { asset in
            ModelAsset(path: asset.path.replacingOccurrences(of: "-epoch-99-avg-1", with: ""),
                       url: asset.url, sha256: asset.sha256, bytes: asset.bytes)
        }
        generic.sha256 = ModelStore.packageDigest(try #require(generic.assets))
        variants.append(generic)
        let update = try CatalogUpdate.verified(signed(variants), publicKey: feed.publicKey, bundled: bundled)
        #expect(update.models == variants)
    }
}
