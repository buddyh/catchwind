import Foundation
import Testing
@testable import DictationCore

@Suite struct ManifestSourceTests {
    func data(generatedAt: String, checkedAt: String? = nil, schema: Int = 1) throws -> Data {
        var m = try loadFixtureManifest()
        m.generatedAt = generatedAt
        m.checkedAt = checkedAt
        m.schema = schema
        return try JSONEncoder().encode(m)
    }

    @Test func publishedSizeIsOptional() throws {
        #expect(try loadFixtureManifest().models.allSatisfy { $0.weightsBytes == nil })
        let entry = #"{"leaderboardId": "org/m", "averageWER": 5, "scores": {}, "weightsBytes": 289190428}"#
        #expect(try JSONDecoder().decode(RadarManifest.Entry.self, from: Data(entry.utf8)).weightsBytes == 289_190_428)
    }

    @Test func newerFetchedWins() throws {
        let m = ManifestSource.choose(bundled: try data(generatedAt: "2026-12-16T00:00:00Z"),
                                      fetched: try data(generatedAt: "2026-12-20T00:00:00Z"))
        #expect(m?.generatedAt == "2026-12-20T00:00:00Z")
    }

    @Test func olderFetchedLoses() throws {
        let m = ManifestSource.choose(bundled: try data(generatedAt: "2026-12-16T00:00:00Z"),
                                      fetched: try data(generatedAt: "2026-12-01T00:00:00Z"))
        #expect(m?.generatedAt == "2026-12-16T00:00:00Z")
    }

    @Test func sameContentPrefersTheLaterCheck() throws {
        let content = "2026-12-16T00:00:00Z"
        func chosen(bundled: String?, fetched: String?) throws -> String? {
            ManifestSource.choose(bundled: try data(generatedAt: content, checkedAt: bundled),
                                  fetched: try data(generatedAt: content, checkedAt: fetched))?.checkedAt
        }
        #expect(try chosen(bundled: "2026-12-17T00:00:00Z", fetched: "2026-12-24T00:00:00Z") == "2026-12-24T00:00:00Z")
        #expect(try chosen(bundled: "2026-12-24T00:00:00Z", fetched: "2026-12-17T00:00:00Z") == "2026-12-24T00:00:00Z")
        #expect(try chosen(bundled: nil, fetched: "2026-12-17T00:00:00Z") == "2026-12-17T00:00:00Z")
        #expect(try chosen(bundled: "2026-12-17T00:00:00Z", fetched: nil) == "2026-12-17T00:00:00Z")
        #expect(try chosen(bundled: "2026-12-17T00:00:00Z", fetched: "not a date") == "2026-12-17T00:00:00Z")
    }

    @Test func newerContentWinsOverALaterCheck() throws {
        let m = ManifestSource.choose(
            bundled: try data(generatedAt: "2026-12-16T00:00:00Z", checkedAt: "2026-12-24T00:00:00Z"),
            fetched: try data(generatedAt: "2026-12-20T00:00:00Z", checkedAt: "2026-12-20T00:00:00Z"))
        #expect(m?.generatedAt == "2026-12-20T00:00:00Z")
    }

    @Test func malformedFetchedFallsBackToBundled() throws {
        let m = ManifestSource.choose(bundled: try data(generatedAt: "2026-12-16T00:00:00Z"),
                                      fetched: Data("<html>404</html>".utf8))
        #expect(m?.generatedAt == "2026-12-16T00:00:00Z")
    }

    @Test func unknownSchemaIsIgnored() throws {
        let m = ManifestSource.choose(bundled: try data(generatedAt: "2026-12-16T00:00:00Z"),
                                      fetched: try data(generatedAt: "2026-12-20T00:00:00Z", schema: 2))
        #expect(m?.generatedAt == "2026-12-16T00:00:00Z")
    }

    @Test func nothingUsable() {
        #expect(ManifestSource.choose(bundled: nil, fetched: Data("{}".utf8)) == nil)
    }
}

@Suite struct ManifestMetadataTests {
    @Test func liveManifestStillDecodes() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../radar/v1.json").standardized
        let manifest = try RadarManifest.decode(Data(contentsOf: url))
        #expect(!manifest.models.isEmpty)
    }

    @Test func optionalMetadataDecodes() throws {
        let json = """
        {"leaderboardId":"nvidia/x","rank":3,"averageWER":5.1,"rtfx":900,"scores":{},"runtime":null,
         "kind":"open","released":"2025-08-04","license":"cc-by-4.0","parameters":627057286,"downloads":526901}
        """
        let e = try JSONDecoder().decode(RadarManifest.Entry.self, from: Data(json.utf8))
        #expect(e.kind == "open")
        #expect(e.released == "2025-08-04")
        #expect(e.parameters == 627_057_286)
    }
}
