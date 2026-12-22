import Foundation
import Testing
@testable import DictationCore

@Suite struct RadarFrontierTests {
    private let nano = "cohere-transcribe-2.0-nano"
    private let parakeet = "parakeet-tdt-0.6b-v3"
    private let large = "cohere-transcribe-2.0"

    /// The catalog that ships with the app.
    private func catalog() throws -> RuntimeCatalog {
        try RuntimeCatalog.decode(Data(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("data/runtime-catalog.json")))
    }

    /// Ultra next to the active Parakeet v3, with the scores and size each test needs.
    private func compare(wer: Double, bytes: Int64, ms: Double?, guardWER: Double? = nil) throws -> RadarCandidate? {
        var manifest = try loadFixtureManifest()
        manifest.models.removeAll { $0.runtime?.id == nano || $0.runtime?.id == large }
        for i in manifest.models.indices {
            guard let id = manifest.models[i].runtime?.id else { continue }
            let mine = id == "parakeet-ultra"
            manifest.models[i].averageWER = mine ? wer : 7
            for set in manifest.datasets { manifest.models[i].scores[set] = mine ? wer : 7 }
            if mine, let guardWER { manifest.models[i].scores["urgent24"] = guardWER }
            manifest.models[i].runtime?.bytes = mine ? bytes : 900_000_000
        }
        var times: [String: Double] = [parakeet: 300]
        times["parakeet-ultra"] = ms
        let result = RadarScorer.evaluate(manifest: manifest, activeRuntimeID: parakeet,
                                          speeds: MacSpeeds(machines: ["Mac": times]),
                                          policy: RadarPolicy(sizeLimit: .unlimited))
        return result.upgrades.first
    }

    @Test func fasterModelIsSuggested() throws {
        let c = try #require(try compare(wer: 7.1, bytes: 900_000_000, ms: 150))
        #expect(c.reason == .faster)
        #expect(c.timesFaster == 2)
        #expect(c.comparison(with: "X") == "2.0 times as fast as X on the same Mac. 0.10 points higher average WER.")
    }

    @Test func smallerModelIsSuggested() throws {
        #expect(try compare(wer: 7.15, bytes: 400_000_000, ms: nil)?.reason == .smaller)
        #expect(try compare(wer: 7, bytes: 400_000_000, ms: 360)?.reason == .smaller)
        #expect(try compare(wer: 7, bytes: 400_000_000, ms: 380) == nil) // too slow
    }

    @Test func aFasterModelMayNotBeMuchLarger() throws {
        // Without this, smaller, faster and smaller again could lead back to the first model.
        #expect(try compare(wer: 7, bytes: 1_125_000_000, ms: 150)?.reason == .faster)
        #expect(try compare(wer: 7, bytes: 1_126_000_000, ms: 150) == nil)
    }

    @Test func accuracyComesFirst() throws {
        #expect(try compare(wer: 6, bytes: 400_000_000, ms: 100)?.reason == .moreAccurate)
    }

    @Test func smallDifferencesAreSilent() throws {
        #expect(try compare(wer: 7, bytes: 900_000_000, ms: 210) == nil)      // saves only 90 ms
        #expect(try compare(wer: 7, bytes: 700_000_000, ms: 300) == nil)      // a little smaller
        #expect(try compare(wer: 7.16, bytes: 400_000_000, ms: 100) == nil)   // too many mistakes
        #expect(try compare(wer: 7, bytes: 400_000_000, ms: 100, guardWER: 7.6) == nil) // worse in noise
    }

    @Test func timesFromDifferentMacsAreNotCompared() {
        let speeds = MacSpeeds(machines: ["A": ["x": 10], "B": ["y": 20], "C": ["x": 5, "y": 6]])
        #expect(speeds.times("x", "y")?.a == 5)
        #expect(MacSpeeds(machines: ["A": ["x": 10], "B": ["y": 20]]).times("x", "y") == nil)
        #expect(MacSpeeds(machines: ["A": ["x": 0, "y": 20]]).times("x", "y") == nil)
    }

    @Test func frontierKeepsAModelThatIsOnlyFaster() throws {
        let models = try catalog().models
        func candidate(_ i: Int, wer: Double, bytes: Int64) -> RadarCandidate {
            var m = models[i]
            m.bytes = bytes
            return RadarCandidate(model: m, averageWER: wer, gain: 1, setWins: 9, setCount: 9)
        }
        let a = candidate(0, wer: 5, bytes: 100), b = candidate(1, wer: 5.5, bytes: 200)
        #expect(RadarScorer.paretoFront([a, b]) == [a])
        func front(_ x: Double, _ y: Double) -> [RadarCandidate] {
            RadarScorer.paretoFront([a, b], speeds: MacSpeeds(machines: ["Mac": [a.model.id: x, b.model.id: y]]))
        }
        #expect(front(200, 100) == [a, b])
        #expect(front(105, 100) == [a]) // the same speed, give or take
    }

    @Test func theFourBitVersionUsesItsModelsScores() throws {
        let catalog = try catalog()
        let manifest = try loadFixtureManifest().addingVariants(from: catalog)
        let q4 = try #require(manifest.entry(runtimeID: "cohere-transcribe-2.0-q4"))
        #expect(q4.averageWER == 4.97)
        #expect(manifest.addingVariants(from: catalog) == manifest) // adds nothing twice

        func suggested(from id: String, _ limit: RadarSizeLimit) -> [String] {
            RadarScorer.evaluate(manifest: manifest, activeRuntimeID: id, speeds: catalog.macSpeeds ?? .init(),
                                 policy: RadarPolicy(sizeLimit: limit)).upgrades.map(\.model.id)
        }
        #expect(suggested(from: nano, .oneGB) == [])
        #expect(suggested(from: nano, .twoGB) == ["cohere-transcribe-2.0-q4"])
        #expect(suggested(from: nano, .unlimited) == ["cohere-transcribe-2.0-q4"])
        #expect(suggested(from: large, .twoGB) == ["cohere-transcribe-2.0-q4"]) // smaller, as accurate
        #expect(suggested(from: large, .oneGB) == ["cohere-transcribe-2.0-q4"]) // needs no more room than now
        #expect(suggested(from: "cohere-transcribe-2.0-q4", .unlimited) == [])
    }

    @Test func everySpeedBelongsToACatalogModel() throws {
        let catalog = try catalog()
        let speeds = try #require(catalog.macSpeeds)
        // The published manifest names the first file, and older apps know only that one.
        #expect(catalog.models.first { $0.leaderboardId == "CohereLabs/cohere-transcribe-2.0" }?.id == large)
        #expect(Set(speeds.machines.values.flatMap(\.keys)).isSubset(of: Set(catalog.models.map(\.id))))
        #expect(Set(catalog.models.map(\.id)).count == catalog.models.count)
        #expect(Set(catalog.models.map(\.file)).count == catalog.models.count)
    }

    @Test func aFasterModelMustBeFasterHere() {
        func verdict(_ ms: Double) -> ABTiming.Verdict {
            ABTiming.verdict(active: ClipTimings(shortClip: [50], longClip: [200]),
                             candidate: ClipTimings(shortClip: [50], longClip: [ms]))
        }
        #expect(verdict(150).confirms(.faster))
        #expect(!verdict(210).confirms(.faster))
        #expect(verdict(210).confirms(.smaller))
    }
}
