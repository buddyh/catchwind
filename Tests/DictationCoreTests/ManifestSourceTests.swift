import Foundation
import Testing
@testable import DictationCore

@Suite struct ManifestSourceTests {
    private let now = RadarManifest.date(from: "2026-12-28T12:00:00Z")!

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
                                      fetched: try data(generatedAt: "2026-12-20T00:00:00Z"), now: now)
        #expect(m?.generatedAt == "2026-12-20T00:00:00Z")
    }

    @Test func olderFetchedLoses() throws {
        let m = ManifestSource.choose(bundled: try data(generatedAt: "2026-12-16T00:00:00Z"),
                                      fetched: try data(generatedAt: "2026-12-01T00:00:00Z"), now: now)
        #expect(m?.generatedAt == "2026-12-16T00:00:00Z")
    }

    @Test func sameContentPrefersTheLaterCheck() throws {
        let content = "2026-12-16T00:00:00Z"
        func chosen(bundled: String?, fetched: String?) throws -> String? {
            ManifestSource.choose(bundled: try data(generatedAt: content, checkedAt: bundled),
                                  fetched: try data(generatedAt: content, checkedAt: fetched), now: now)?.checkedAt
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
            fetched: try data(generatedAt: "2026-12-20T00:00:00Z", checkedAt: "2026-12-20T00:00:00Z"), now: now)
        #expect(m?.generatedAt == "2026-12-20T00:00:00Z")
    }

    @Test func staleOrEmptyResponsesCannotOverwriteANewerCache() throws {
        let newest = try RadarManifest.decode(data(generatedAt: "2026-12-20T00:00:00Z", checkedAt: "2026-12-21T00:00:00Z"))
        var stale = newest
        stale.checkedAt = stale.generatedAt
        #expect(!ManifestSource.canReplace(newest, with: stale, now: now))
        stale.generatedAt = "2026-12-19T00:00:00Z"
        #expect(!ManifestSource.canReplace(newest, with: stale, now: now))
        #expect(ManifestSource.canReplace(newest, with: newest, now: now))
        var empty = newest
        empty.models = []
        #expect(!ManifestSource.canReplace(newest, with: empty, now: now))
    }

    @Test func futureCheckIsRepairableWithoutRollingBackValidScores() throws {
        let content = "2026-12-27T00:00:00Z"
        let bad = try data(generatedAt: content, checkedAt: "2026-12-28T12:05:01Z")
        let bundle = try data(generatedAt: "2026-12-20T00:00:00Z")
        let cache = try #require(ManifestSource.choose(bundled: bundle, fetched: bad, now: now))
        #expect(cache.generatedAt == content)
        #expect(cache.checkedAt == nil)
        let repaired = try RadarManifest.decode(data(generatedAt: content, checkedAt: "2026-12-28T12:00:00Z"))
        let original = try RadarManifest.decode(bad)
        #expect(ManifestSource.canReplace(original, with: repaired, now: now))
        #expect(ManifestSource.canReplace(cache, with: repaired, now: now))
        #expect(!ManifestSource.canReplace(repaired, with: original, now: now))
        var older = repaired
        older.generatedAt = "2026-12-26T00:00:00Z"
        #expect(!ManifestSource.canReplace(original, with: older, now: now))
        #expect(!ManifestSource.canReplace(cache, with: older, now: now))
    }

    @Test func impossibleContentDateCannotBlockARepairOrReplaceValidData() throws {
        let future = try data(generatedAt: "2027-01-01T00:00:00Z", checkedAt: "2027-01-01T00:00:00Z")
        let current = try data(generatedAt: "2026-12-27T00:00:00Z", checkedAt: "2026-12-28T12:00:00Z")
        let valid = try RadarManifest.decode(current)
        let impossible = try RadarManifest.decode(future)
        #expect(ManifestSource.canReplace(impossible, with: valid, now: now))
        #expect(!ManifestSource.canReplace(valid, with: impossible, now: now))
        #expect(ManifestSource.choose(bundled: current, fetched: future, now: now) == valid)
        #expect(ManifestSource.choose(bundled: nil, fetched: future, now: now) == nil)
    }

    @Test func verificationWithinClockToleranceStillProtectsANewerCheck() throws {
        let date = "2026-12-27T00:00:00Z"
        let current = try RadarManifest.decode(data(generatedAt: date, checkedAt: "2026-12-28T12:05:00Z"))
        let older = try RadarManifest.decode(data(generatedAt: date, checkedAt: "2026-12-28T12:00:00Z"))
        #expect(!ManifestSource.canReplace(current, with: older, now: now))
        #expect(ManifestSource.canReplace(older, with: current, now: now))
    }

    @Test func cacheBecomingValidBetweenLaunchAndRetryWinsOverOldHTTPResponse() throws {
        let bundle = try data(generatedAt: "2026-12-23T10:00:00Z")
        let stamp = "2026-12-28T12:06:00Z"
        let cache = try data(generatedAt: stamp, checkedAt: stamp)
        let older = try data(generatedAt: "2026-12-27T12:06:00Z", checkedAt: "2026-12-27T12:06:00Z")
        let start = ManifestSource.choose(bundled: bundle, fetched: cache, now: now)
        #expect(start?.generatedAt == "2026-12-23T10:00:00Z")
        #expect(ManifestSource.acceptsRefresh(older, current: start, cache: cache, now: now))
        #expect(!ManifestSource.acceptsRefresh(older, current: start, cache: cache, now: now + 900))
        #expect(ManifestSource.acceptsRefresh(cache, current: start, cache: cache, now: now + 900))
    }

    @Test func missingCorruptOrRolledBackCacheKeepsNewerInMemoryScores() throws {
        let bundle = try data(generatedAt: "2026-12-23T10:00:00Z")
        let old = try data(generatedAt: "2026-12-27T10:00:00Z")
        let stamp = "2026-12-28T10:00:00Z"
        let memory = try RadarManifest.decode(data(generatedAt: stamp, checkedAt: stamp))
        for disk in [nil, old, Data("broken".utf8)] as [Data?] {
            #expect(ManifestSource.choose(bundled: bundle, fetched: disk, retaining: memory, now: now) == memory)
        }
        let next = try data(generatedAt: stamp, checkedAt: "2026-12-28T11:00:00Z")
        #expect(ManifestSource.choose(bundled: bundle, fetched: next, retaining: memory, now: now)?.checkedAt
                == "2026-12-28T11:00:00Z")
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
