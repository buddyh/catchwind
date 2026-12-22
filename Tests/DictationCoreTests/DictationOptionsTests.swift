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

    @Test func languageFallsBackToOneTheModelHas() {
        #expect(DictationLanguage.resolve("fr", modelLanguages: ["en", "fr"]) == "fr")
        #expect(DictationLanguage.resolve("fr", modelLanguages: ["en"]) == "en")
        #expect(DictationLanguage.resolve("fr", modelLanguages: ["de", "it"]) == "de")
        #expect(DictationLanguage.resolve("fr", modelLanguages: []) == "fr")
        #expect(DictationLanguage.name("fr", locale: Locale(identifier: "en")) == "French")
    }

    @Test func theRadarOnlySuggestsModelsForTheChosenLanguage() throws {
        // Nano has French. Without it, the English-only models are left.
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
