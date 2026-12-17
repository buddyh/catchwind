import Testing
@testable import DictationCore

@Suite struct WordErrorRateTests {
    @Test func normalizesCaseAndPunctuation() {
        #expect(WordErrorRate.normalize("Hello, World! It's a re-run.") == ["hello", "world", "it's", "a", "re", "run"])
        #expect(WordErrorRate.normalize("Don\u{2019}t  stop\u{2014}now") == ["don't", "stop", "now"])
        #expect(WordErrorRate.normalize("  ...  ") == [])
        #expect(WordErrorRate.normalize("Caf\u{E9} on Fremont") == ["cafe", "on", "fremont"])
    }

    @Test func exactMatchHasNoErrors() {
        let e = WordErrorRate.errors(reference: "Merge the branch into main.", hypothesis: "merge the branch into main")
        #expect(e == WordErrors(errors: 0, words: 5))
        #expect(e.percent == 0)
    }

    @Test func countsSubstitutionsDeletionsAndInsertions() {
        // one substitution (brewery -> bakery), one deletion (the), one insertion (please)
        let e = WordErrorRate.errors(reference: "call the brewery about the invoice",
                                     hypothesis: "please call the bakery about invoice")
        #expect(e == WordErrors(errors: 3, words: 6))
        #expect(e.percent == 50)
    }

    @Test func emptyHypothesisDeletesEveryWord() {
        #expect(WordErrorRate.errors(reference: "one two three", hypothesis: "") == WordErrors(errors: 3, words: 3))
        #expect(WordErrorRate.errors(reference: "", hypothesis: "extra") == WordErrors(errors: 1, words: 0))
        #expect(WordErrors(errors: 1, words: 0).percent == 0)
    }

    @Test func totalsAdd() {
        let sum = WordErrors(errors: 1, words: 10) + WordErrors(errors: 2, words: 20)
        #expect(sum == WordErrors(errors: 3, words: 30))
        #expect(sum.percent == 10)
    }
}
