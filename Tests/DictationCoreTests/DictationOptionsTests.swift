import Foundation
import Testing
@testable import DictationCore

@Suite struct DictationOptionsTests {
    @Test func limitsRoundTripAndBadValuesGiveTheStandard() {
        for limit in HandsFreeLimit.allCases { #expect(HandsFreeLimit(saved: limit.rawValue) == limit) }
        for bad in [nil, "", "0", "never"] as [String?] { #expect(HandsFreeLimit(saved: bad) == .fifteenMinutes) }
        #expect(HandsFreeLimit.unlimited.seconds == nil)
        #expect(HandsFreeLimit.standard.seconds == 900)
    }

    @Test func aMultichannelMicrophoneKeepsItsLevel() {
        #expect(MonoMix.mix([[0, 0], [0.5, -0.5], [0, 0], [0, 0]]) == [0.5, -0.5])
        #expect(MonoMix.mix([[0.001, 0.001], [0.5, -0.5]]) == [0.5, -0.5]) // a noisy unused input
        #expect(MonoMix.mix([[0.25, 0.5], [0.75, 0]]) == [0.5, 0.25])
        #expect(MonoMix.mix([[0.1, 0.2]]) == [0.1, 0.2])
        #expect(MonoMix.mix([[0, 0], [0, 0]]) == [0, 0])
        #expect(MonoMix.mix([]) == [])
        #expect(MonoMix.mix([[.nan], [0.1]]) == [0.1])
        #expect(MonoMix.mix([[.nan, 0.5], [.infinity, 0]]) == [0, 0.5])
    }

    @Test func languageFallsBackToOneTheModelHas() {
        #expect(DictationLanguage.resolve("fr", modelLanguages: ["en", "fr"]) == "fr")
        #expect(DictationLanguage.resolve("fr", modelLanguages: ["en"]) == "en")
        #expect(DictationLanguage.resolve("fr", modelLanguages: ["de", "it"]) == "de")
        #expect(DictationLanguage.resolve("fr", modelLanguages: []) == "fr")
        #expect(DictationLanguage.name("fr", locale: Locale(identifier: "en")) == "French")
    }

    @Test func theRadarOnlySuggestsModelsForTheChosenLanguage() throws {
        // Nano has French. No model in the catalog has Swedish.
        let manifest = try loadFixtureManifest()
        func upgrades(_ language: String, _ manifest: RadarManifest) -> [String] {
            var policy = RadarPolicy(sizeLimit: .unlimited)
            policy.language = language
            let result = RadarScorer.evaluate(manifest: manifest, activeRuntimeID: "parakeet-tdt-0.6b-v3", policy: policy)
            return result.upgrades.map(\.model.id)
        }
        #expect(upgrades("fr", manifest).contains("cohere-transcribe-2.0-nano"))
        #expect(upgrades("sv", manifest).isEmpty)
    }
}
