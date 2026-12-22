import Testing
@testable import DictationCore

@Suite struct RadarSizeLimitTests {
    @Test func standardLimitIsOneGiB() {
        #expect(RadarSizeLimit.standard.maxBytes == 1_073_741_824)
        #expect(RadarPolicy().maxBytes == 1_073_741_824)
    }

    @Test func savedValuesRoundTrip() {
        for limit in RadarSizeLimit.allCases { #expect(RadarSizeLimit(saved: limit.rawValue) == limit) }
    }

    @Test func badSavedValuesGiveTheStandardLimit() {
        for bad in [nil, "", "2", "4GB", "none"] as [String?] { #expect(RadarSizeLimit(saved: bad) == .oneGB) }
    }

    @Test(arguments: [(RadarSizeLimit.oneGB, false), (.twoGB, false), (.threeGB, true), (.unlimited, true)])
    func limitDecidesWhetherTheLargeModelIsSuggested(limit: RadarSizeLimit, suggested: Bool) throws {
        // Cohere Transcribe 2 is 2.35 GB and passes every other rule.
        let result = RadarScorer.evaluate(manifest: try loadFixtureManifest(), activeRuntimeID: "cohere-transcribe-2.0-nano",
                                          policy: RadarPolicy(sizeLimit: limit))
        #expect(result.upgrades.map(\.model.id) == (suggested ? ["cohere-transcribe-2.0"] : []))
        #expect(result.overSizeLimit.map(\.model.id) == (suggested ? [] : ["cohere-transcribe-2.0"]))
    }

    @Test func aModelExactlyAtTheLimitIsSuggested() throws {
        var manifest = try loadFixtureManifest()
        let i = try #require(manifest.models.firstIndex { $0.runtime?.id == "cohere-transcribe-2.0" })
        manifest.models[i].runtime?.bytes = RadarSizeLimit.twoGB.maxBytes
        func evaluate() -> RadarResult {
            RadarScorer.evaluate(manifest: manifest, activeRuntimeID: "cohere-transcribe-2.0-nano",
                                 policy: RadarPolicy(sizeLimit: .twoGB))
        }
        #expect(evaluate().upgrades.count == 1)
        manifest.models[i].runtime?.bytes += 1
        #expect(evaluate().upgrades.isEmpty)
        #expect(evaluate().overSizeLimit.count == 1)
    }

    @Test func onlySizeCountsAsOverTheLimit() throws {
        // Also fails the license rule, so a larger limit wouldn't help.
        var manifest = try loadFixtureManifest()
        let i = try #require(manifest.models.firstIndex { $0.runtime?.id == "cohere-transcribe-2.0" })
        manifest.models[i].runtime?.license = "other"
        #expect(RadarScorer.evaluate(manifest: manifest, activeRuntimeID: "cohere-transcribe-2.0-nano").overSizeLimit.isEmpty)
    }

    @Test func aLargeModelBeatenByASmallOneIsNotMentioned() throws {
        // From Parakeet, both Cohere models are better. Make the large one worse than Nano.
        var manifest = try loadFixtureManifest()
        let i = try #require(manifest.models.firstIndex { $0.runtime?.id == "cohere-transcribe-2.0" })
        manifest.models[i].averageWER = 6.0
        let result = RadarScorer.evaluate(manifest: manifest, activeRuntimeID: "parakeet-tdt-0.6b-v3")
        #expect(result.upgrades.map(\.model.id) == ["cohere-transcribe-2.0-nano"])
        #expect(result.overSizeLimit.isEmpty)
    }
}
