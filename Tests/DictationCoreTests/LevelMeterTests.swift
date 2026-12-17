import Testing
@testable import DictationCore

@Suite struct LevelMeterTests {
    @Test func silenceIsZeroAndLoudIsFull() {
        #expect(LevelMeter.normalized(rms: 0) == 0)
        #expect(LevelMeter.normalized(rms: 0.0001) == 0)   // -80 dB
        #expect(LevelMeter.normalized(rms: 0.5) == 1)      // -6 dB
    }

    @Test func midRangeIsBetween() {
        let v = LevelMeter.normalized(rms: 0.02)           // about -34 dB
        #expect(v > 0.3 && v < 0.7)
    }

    @Test func rmsOfASquareWave() {
        let samples: [Float] = [0.5, -0.5, 0.5, -0.5]
        let r = samples.withUnsafeBufferPointer(LevelMeter.rms)
        #expect(abs(r - 0.5) < 0.0001)
    }

    @Test func newReadingsScrollInFromTheRight() {
        var m = LevelMeter(count: 3)
        m.push(rms: 0.5)
        #expect(m.heights == [0, 0, 1])
        m.push(rms: 0)
        #expect(m.heights[1] == 1)
        #expect(m.heights[2] > 0 && m.heights[2] < 1)  // falls gently
    }

    @Test func resetClears() {
        var m = LevelMeter(count: 4)
        m.push(rms: 0.5)
        m.reset()
        #expect(m.heights == [0, 0, 0, 0])
    }
}
