import Foundation
import Testing
@testable import DictationCore

@Suite struct CatalogModelDisplayTests {
    func model(languages: [String]) -> CatalogModel {
        CatalogModel(id: "m", leaderboardId: "org/m", displayName: "M", license: "Apache-2.0",
                     languages: languages, minEngine: "0.6.0", quant: "Q8_0", file: "m.gguf",
                     revision: "abc", url: URL(string: "https://example.invalid/m.gguf")!,
                     sha256: String(repeating: "0", count: 64), bytes: 1)
    }

    @Test func englishOnly() {
        #expect(model(languages: ["en"]).detailLine() == "transcribe.cpp · Q8_0 · Apache-2.0 · English")
    }

    @Test func fewLanguagesAreNamed() {
        #expect(model(languages: ["en", "fr"]).languageSummary() == "English, French")
    }

    @Test func manyLanguagesAreCounted() {
        #expect(model(languages: ["en", "fr", "de", "es", "it"]).languageSummary() == "5 languages")
    }

    @Test func noLanguagesDropsTheSegment() {
        #expect(model(languages: []).detailLine() == "transcribe.cpp · Q8_0 · Apache-2.0")
    }
}
