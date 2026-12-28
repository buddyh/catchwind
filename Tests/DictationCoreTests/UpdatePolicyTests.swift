import Testing
@testable import DictationCore

@Suite struct UpdatePolicyTests {
    @Test(arguments: [nil, "", "  ", "\n"] as [String?])
    func missingKeyTurnsUpdatesOff(key: String?) {
        #expect(!UpdatePolicy.isEnabled(publicKey: key))
    }

    @Test func aKeyTurnsUpdatesOn() {
        #expect(UpdatePolicy.isEnabled(publicKey: String(repeating: "A", count: 43) + "="))
    }
}

@MainActor
@Suite struct RelaunchGateTests {
    @Test(arguments: [true, false]) func testingAndDictationCanEndInEitherOrder(testFirst: Bool) {
        let gate = RelaunchGate()
        var runs = 0
        gate.comparisonChanged(isRunning: true)
        #expect(gate.hold { runs += 1 })
        gate.dictationChanged(isDictating: true)
        if testFirst { gate.comparisonChanged(isRunning: false) } else { gate.dictationChanged(isDictating: false) }
        #expect(runs == 0)
        if testFirst { gate.dictationChanged(isDictating: false) } else { gate.comparisonChanged(isRunning: false) }
        gate.comparisonChanged(isRunning: false)
        #expect(runs == 1)
        #expect(!gate.hold { runs += 1 })
    }

    @Test(arguments: [true, false]) func fileAndDictationCanFinishInEitherOrder(fileFirst: Bool) {
        let gate = RelaunchGate()
        var runs = 0
        gate.fileChanged(isOpen: true)
        #expect(gate.hold { runs += 1 })
        gate.dictationChanged(isDictating: true)
        if fileFirst { gate.fileChanged(isOpen: false) } else { gate.dictationChanged(isDictating: false) }
        #expect(runs == 0)
        if fileFirst { gate.dictationChanged(isDictating: false) } else { gate.fileChanged(isOpen: false) }
        gate.fileChanged(isOpen: false)
        #expect(runs == 1)
    }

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
