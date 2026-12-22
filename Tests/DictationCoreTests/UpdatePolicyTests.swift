import Testing
@testable import DictationCore

@Suite struct UpdatePolicyTests {
    @Test(arguments: [nil, "", "  ", "\n"] as [String?])
    func missingKeyTurnsUpdatesOff(key: String?) {
        #expect(!UpdatePolicy.isEnabled(publicKey: key))
    }

    @Test func aKeyTurnsUpdatesOn() {
        #expect(UpdatePolicy.isEnabled(publicKey: "pfIShU4dEXqPd5ObYNfDBiQWcXozk7estwzTnF9BamQ="))
    }
}

@MainActor
@Suite struct RelaunchGateTests {
    @Test func relaunchGoesAheadWhenIdle() {
        let gate = RelaunchGate()
        var runs = 0
        #expect(!gate.hold { runs += 1 })
        gate.dictationChanged(isDictating: true)
        gate.dictationChanged(isDictating: false)
        #expect(runs == 0) // the caller already went ahead
    }

    @Test func relaunchWaitsUntilDictationEnds() {
        let gate = RelaunchGate()
        var runs = 0
        gate.dictationChanged(isDictating: true) // recording
        #expect(gate.hold { runs += 1 })
        gate.dictationChanged(isDictating: true) // transcribing, then inserting
        #expect(runs == 0)
        gate.dictationChanged(isDictating: false)
        #expect(runs == 1)
    }

    @Test func aHeldRelaunchRunsOnlyOnce() {
        let gate = RelaunchGate()
        var runs = 0
        gate.dictationChanged(isDictating: true)
        #expect(gate.hold { runs += 1 })
        gate.dictationChanged(isDictating: false)
        gate.dictationChanged(isDictating: true)
        gate.dictationChanged(isDictating: false)
        #expect(runs == 1)
    }

    /// Sparkle's install step is held first. If a new dictation starts before
    /// macOS asks the app to quit, the quit is held too.
    @Test func aSecondDictationHoldsTheQuit() {
        let gate = RelaunchGate()
        var steps: [String] = []
        gate.dictationChanged(isDictating: true)
        #expect(gate.hold { steps.append("install") })
        gate.dictationChanged(isDictating: false)
        gate.dictationChanged(isDictating: true)
        #expect(gate.hold { steps.append("quit") })
        #expect(steps == ["install"])
        gate.dictationChanged(isDictating: false)
        #expect(steps == ["install", "quit"])
    }
}
