import Foundation
import Testing
@testable import DictationCore

/// The real manifest committed at radar/v1.json (leaderboard v1.19.1).
func loadRepoManifest() throws -> RadarManifest {
    let url = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("radar/v1.json")
    return try RadarManifest.decode(Data(contentsOf: url))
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
        let result = RadarScorer.evaluate(manifest: try loadRepoManifest(), activeRuntimeID: "parakeet-tdt-0.6b-v3")
        #expect(result.upgrades.map(\.model.id) == ["cohere-transcribe-2.0-nano"])
        let nano = try #require(result.upgrades.first)
        #expect(nano.gain == 1.27)
        #expect(nano.setWins == 9)
    }

    @Test func parakeetToUltraIsSilent() throws {
        // Ultra improves by 0.48 points, under the 0.50 bar.
        let manifest = try loadRepoManifest().withoutRuntime("cohere-transcribe-2.0-nano")
        let result = RadarScorer.evaluate(manifest: manifest, activeRuntimeID: "parakeet-tdt-0.6b-v3")
        #expect(result.upgrades.isEmpty)
    }

    @Test func nanoToCohere2BIsSilentOverOneGigabyte() throws {
        let result = RadarScorer.evaluate(manifest: try loadRepoManifest(), activeRuntimeID: "cohere-transcribe-2.0-nano")
        #expect(result.upgrades.isEmpty)
    }

    @Test func nanoToCohere2BAlertsWithALargerCap() throws {
        var policy = RadarPolicy()
        policy.maxBytes = 3_000_000_000
        let result = RadarScorer.evaluate(manifest: try loadRepoManifest(), activeRuntimeID: "cohere-transcribe-2.0-nano", policy: policy)
        #expect(result.upgrades.map(\.model.id) == ["cohere-transcribe-2.0"])
    }

    @Test func missingPerSetScoreIsSilent() throws {
        let manifest = try loadRepoManifest().editing("cohere-transcribe-2.0-nano") { $0.scores["ami"] = .some(nil) }
        #expect(RadarScorer.evaluate(manifest: manifest, activeRuntimeID: "parakeet-tdt-0.6b-v3").upgrades.isEmpty)
    }

    @Test func guardSetRegressionIsSilent() throws {
        // Nano gets 0.6 points worse than Parakeet on URGENT24 (11.52 -> 12.12).
        let manifest = try loadRepoManifest().editing("cohere-transcribe-2.0-nano") { $0.scores["urgent24"] = 12.12 }
        #expect(RadarScorer.evaluate(manifest: manifest, activeRuntimeID: "parakeet-tdt-0.6b-v3").upgrades.isEmpty)
    }

    @Test func newerEngineRequirementIsSilent() throws {
        let manifest = try loadRepoManifest().editing("cohere-transcribe-2.0-nano") { $0.runtime?.minEngine = "0.7.0" }
        #expect(RadarScorer.evaluate(manifest: manifest, activeRuntimeID: "parakeet-tdt-0.6b-v3").upgrades.isEmpty)
    }

    @Test func unknownActiveModelIsSilent() throws {
        #expect(RadarScorer.evaluate(manifest: try loadRepoManifest(), activeRuntimeID: "not-in-manifest") == .none)
    }

    @Test func betterModelsWithoutArtifactsAreListedAsWaiting() throws {
        let result = RadarScorer.evaluate(manifest: try loadRepoManifest(), activeRuntimeID: "parakeet-tdt-0.6b-v3")
        #expect(result.waitingOnRuntime.contains("TheStageAI/thewhisper-large-v3-turbo"))
        #expect(!result.waitingOnRuntime.contains("FermionResearch/Phonon-2.5-English")) // 7.05 is worse
    }

    @Test func exactlyEightPercentGainPasses() throws {
        // 8.75 -> 8.05 is a gain of exactly 0.70 = 8%; 0.08 * 8.75 is 0.7000000000000001 in floating point.
        let manifest = try loadRepoManifest()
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
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("radar/v1.json")
        var json = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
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
