import Foundation
import Testing
@testable import DictationCore

/// A saved copy of radar/v1.json (leaderboard v1.20.0). The live file changes
/// with the daily job, so tests with exact figures use this one.
func fixtureManifestData() throws -> Data {
    try Data(contentsOf: URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().appendingPathComponent("Fixtures/radar-v1.json"))
}

func loadFixtureManifest() throws -> RadarManifest {
    try RadarManifest.decode(fixtureManifestData())
}

private extension RadarManifest {
    /// Drop the runnable artifact for one model, as if it weren't in the catalog.
    func withoutRuntime(_ id: String) -> RadarManifest {
        var m = self
        m.models = m.models.map { e in
            var e = e
            if e.runtime?.id == id { e.runtime = nil }
            return e
        }
        return m
    }

    func editing(_ id: String, _ change: (inout RadarManifest.Entry) -> Void) -> RadarManifest {
        var m = self
        m.models = m.models.map { e in
            var e = e
            if e.runtime?.id == id { change(&e) }
            return e
        }
        return m
    }
}

@Suite struct RadarScorerTests {
    @Test func parakeetToNanoAlerts() throws {
        let result = RadarScorer.evaluate(manifest: try loadFixtureManifest(), activeRuntimeID: "parakeet-tdt-0.6b-v3")
        #expect(result.upgrades.map(\.model.id) == ["cohere-transcribe-2.0-nano"])
        let nano = try #require(result.upgrades.first)
        #expect(nano.gain == 1.27)
        #expect(nano.setWins == 9)
    }

    @Test func canCompareNeedsTheActiveModelsScores() throws {
        let id = "parakeet-tdt-0.6b-v3"
        let manifest = try loadFixtureManifest()
        #expect(RadarScorer.canCompare(manifest: manifest, activeRuntimeID: id))
        #expect(!RadarScorer.canCompare(manifest: manifest.withoutRuntime(id), activeRuntimeID: id))
        let set = try #require(manifest.datasets.first)
        let partial = manifest.editing(id) { $0.scores.removeValue(forKey: set) }
        #expect(!RadarScorer.canCompare(manifest: partial, activeRuntimeID: id))
    }

    @Test func invalidResultsCannotBecomeTheCurrentScoreOrAnUpgrade() throws {
        let manifest = try loadFixtureManifest()
        let active = "parakeet-tdt-0.6b-v3"
        let nano = "cohere-transcribe-2.0-nano"
        let dataset = try #require(manifest.datasets.first)
        for invalid in [-1.0, 101.0, .infinity, .nan] {
            let broken = manifest.editing(active) { $0.averageWER = invalid }
            #expect(!RadarScorer.canCompare(manifest: broken, activeRuntimeID: active))
            let candidate = manifest.editing(nano) { $0.scores[dataset] = invalid }
            #expect(!RadarScorer.evaluate(manifest: candidate, activeRuntimeID: active)
                .upgrades.contains { $0.model.id == nano })
        }
        var duplicate = manifest
        duplicate.datasets.append(dataset)
        #expect(RadarScorer.evaluate(manifest: duplicate, activeRuntimeID: active) == .none)
    }

    @Test func parakeetToUltraIsSilent() throws {
        // Ultra improves by 0.48 points, under the 0.50 bar.
        let manifest = try loadFixtureManifest().withoutRuntime("cohere-transcribe-2.0-nano")
        let result = RadarScorer.evaluate(manifest: manifest, activeRuntimeID: "parakeet-tdt-0.6b-v3")
        #expect(result.upgrades.isEmpty)
    }

    @Test func nanoToCohere2BIsSilentOverOneGigabyte() throws {
        let result = RadarScorer.evaluate(manifest: try loadFixtureManifest(), activeRuntimeID: "cohere-transcribe-2.0-nano")
        #expect(result.upgrades.isEmpty)
    }

    @Test func missingPerSetScoreIsSilent() throws {
        let manifest = try loadFixtureManifest().editing("cohere-transcribe-2.0-nano") { $0.scores["ami"] = .some(nil) }
        #expect(RadarScorer.evaluate(manifest: manifest, activeRuntimeID: "parakeet-tdt-0.6b-v3").upgrades.isEmpty)
    }

    @Test func guardSetRegressionIsSilent() throws {
        // Nano gets 0.6 points worse than Parakeet on URGENT24 (11.52 -> 12.12).
        let manifest = try loadFixtureManifest().editing("cohere-transcribe-2.0-nano") { $0.scores["urgent24"] = 12.12 }
        #expect(RadarScorer.evaluate(manifest: manifest, activeRuntimeID: "parakeet-tdt-0.6b-v3").upgrades.isEmpty)
    }

    @Test func newerEngineRequirementIsSilent() throws {
        let manifest = try loadFixtureManifest().editing("cohere-transcribe-2.0-nano") { $0.runtime?.minEngine = "0.7.0" }
        #expect(RadarScorer.evaluate(manifest: manifest, activeRuntimeID: "parakeet-tdt-0.6b-v3").upgrades.isEmpty)
    }

    @Test func unknownActiveModelIsSilent() throws {
        #expect(RadarScorer.evaluate(manifest: try loadFixtureManifest(), activeRuntimeID: "not-in-manifest") == .none)
    }

    @Test func betterModelsWithoutArtifactsAreListedAsWaiting() throws {
        let result = RadarScorer.evaluate(manifest: try loadFixtureManifest(), activeRuntimeID: "parakeet-tdt-0.6b-v3")
        #expect(result.waitingOnRuntime.contains("TheStageAI/thewhisper-large-v3-turbo"))
        #expect(!result.waitingOnRuntime.contains("FermionResearch/Phonon-2.5-English")) // 7.05 is worse
    }

    @Test func cloudServicesAreNotWaiting() throws {
        var manifest = try loadFixtureManifest()
        let result = RadarScorer.evaluate(manifest: manifest, activeRuntimeID: "cohere-transcribe-2.0-nano")
        #expect(result.waitingOnRuntime == ["AISpeech/aispeech-ASR-pro-1212-hf", "SperoAI/odesa-1-pro",
                                           "ishiki-labs/ishiki-asr-1.0"])

        // Older manifests have no kind, so a web link marks a service.
        for i in manifest.models.indices { manifest.models[i].kind = nil }
        #expect(RadarScorer.evaluate(manifest: manifest, activeRuntimeID: "cohere-transcribe-2.0-nano") == result)
    }

    @Test func openModelWithAWebLinkIsWaiting() throws {
        var manifest = try loadFixtureManifest()
        let i = try #require(manifest.models.firstIndex { $0.leaderboardId == "https://yoob.com/speech-to-text/" })
        manifest.models[i].kind = "open"
        let result = RadarScorer.evaluate(manifest: manifest, activeRuntimeID: "cohere-transcribe-2.0-nano")
        #expect(result.waitingOnRuntime.contains("https://yoob.com/speech-to-text/"))
    }

    @Test func exactlyEightPercentGainPasses() throws {
        // 8.75 -> 8.05 is a gain of exactly 0.70 = 8%; 0.08 * 8.75 is 0.7000000000000001 in floating point.
        let manifest = try loadFixtureManifest()
            .editing("parakeet-tdt-0.6b-v3") { e in
                e.averageWER = 8.75
                for k in e.scores.keys { e.scores[k] = 9.0 }
            }
            .editing("cohere-transcribe-2.0-nano") { e in
                e.averageWER = 8.05
                for k in e.scores.keys { e.scores[k] = 8.5 }
            }
        let result = RadarScorer.evaluate(manifest: manifest, activeRuntimeID: "parakeet-tdt-0.6b-v3")
        #expect(result.upgrades.map(\.model.id).contains("cohere-transcribe-2.0-nano"))
    }

    @Test func nullPerSetScoreInJSONIsSilent() throws {
        var json = try #require(try JSONSerialization.jsonObject(with: fixtureManifestData()) as? [String: Any])
        var models = try #require(json["models"] as? [[String: Any]])
        let i = try #require(models.firstIndex { $0["leaderboardId"] as? String == "CohereLabs/cohere-transcribe-2.0-nano" })
        var scores = try #require(models[i]["scores"] as? [String: Any])
        scores["ami"] = NSNull()
        models[i]["scores"] = scores
        json["models"] = models
        let manifest = try RadarManifest.decode(JSONSerialization.data(withJSONObject: json))
        #expect(RadarScorer.evaluate(manifest: manifest, activeRuntimeID: "parakeet-tdt-0.6b-v3").upgrades.isEmpty)
    }

    @Test func versionCompare() {
        #expect(RadarScorer.versionAtLeast("0.6.0", "0.6.0"))
        #expect(RadarScorer.versionAtLeast("0.10.0", "0.6.1"))
        #expect(!RadarScorer.versionAtLeast("0.6.0", "0.6.1"))
        #expect(!RadarScorer.versionAtLeast("0.6.0", "0.6.1-rc1"))
        #expect(!RadarScorer.versionAtLeast("0.6.0", ""))
    }
}
