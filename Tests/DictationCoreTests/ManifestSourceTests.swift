import Foundation
import Testing
@testable import DictationCore

@Suite struct ManifestSourceTests {
    func data(generatedAt: String, schema: Int = 1) throws -> Data {
        var m = try loadRepoManifest()
        m.generatedAt = generatedAt
        m.schema = schema
        return try JSONEncoder().encode(m)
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
