import Testing
@testable import DictationCore

@Suite struct ABTimingTests {
    func t(_ short: Double, _ long: Double) -> ClipTimings {
        ClipTimings(shortClip: [short + 5, short, short - 5, short, short], longClip: [long, long + 9, long - 9, long, long])
    }

    @Test func fasterCandidatePasses() {
        let v = ABTiming.verdict(active: t(47, 160), candidate: t(39, 73))
        #expect(v.passes)
        #expect(v.shortDeltaMs == -8)
        #expect(v.longDeltaMs == -87)
    }

    @Test func shortClipSlowdownAtLimitPasses() {
        #expect(ABTiming.verdict(active: t(40, 100), candidate: t(190, 120)).passes)
    }

    @Test func shortClipSlowdownOverLimitFails() {
        #expect(!ABTiming.verdict(active: t(40, 100), candidate: t(191, 120)).passes)
    }

    @Test func longClipUnderBudgetPassesEvenIfMuchSlower() {
        // 3x slower, but still under 400 ms.
        #expect(ABTiming.verdict(active: t(40, 100), candidate: t(60, 300)).passes)
    }

    @Test func longClipOverBudgetPassesWithinRatio() {
        #expect(ABTiming.verdict(active: t(40, 500), candidate: t(60, 625)).passes)
    }

    @Test func longClipOverBudgetAndRatioFails() {
        #expect(!ABTiming.verdict(active: t(40, 500), candidate: t(60, 626)).passes)
    }

    @Test func medianHandlesEvenCounts() {
        #expect(ABTiming.median([4, 1, 3, 2]) == 2.5)
        #expect(ABTiming.median([5, 1, 3]) == 3)
        #expect(ABTiming.median([]).isNaN)
    }

    @Test func voiceErrorsJoinTheVerdict() {
        let fast = (t(40, 100), t(39, 98))
        let same = ABTiming.verdict(active: fast.0, candidate: fast.1,
                                    activeVoice: WordErrors(errors: 3, words: 90), candidateVoice: WordErrors(errors: 3, words: 90))
        #expect(same.voiceOK == true)
        #expect(same.passes)
        let worse = ABTiming.verdict(active: fast.0, candidate: fast.1,
                                     activeVoice: WordErrors(errors: 2, words: 90), candidateVoice: WordErrors(errors: 3, words: 90))
        #expect(worse.voiceOK == false)
        #expect(worse.speedOK)
        #expect(!worse.passes)
    }

    @Test func noRecordingsLeavesVoiceOut() {
        let v = ABTiming.verdict(active: t(40, 100), candidate: t(39, 98))
        #expect(v.voiceOK == nil)
        #expect(v.passes)
        let empty = ABTiming.verdict(active: t(40, 100), candidate: t(39, 98), activeVoice: .zero, candidateVoice: .zero)
        #expect(empty.voiceOK == nil)
    }

    @Test func slowCandidateFailsEvenWithFewerErrors() {
        let v = ABTiming.verdict(active: t(40, 500), candidate: t(60, 626),
                                 activeVoice: WordErrors(errors: 5, words: 90), candidateVoice: WordErrors(errors: 1, words: 90))
        #expect(v.voiceOK == true)
        #expect(!v.passes)
    }
}
