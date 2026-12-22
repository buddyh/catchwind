import Testing
@testable import DictationCore

@Suite struct WindlineTests {
    private let places = stride(from: 0.0, through: 1, by: 0.05)

    @Test func linesNeverLeaveTheDrawing() {
        for flow in [Windline.Flow.still, .voice(level: 1), .voice(level: 9), .settling] {
            for line in 0..<Windline.lineCount {
                for x in places {
                    for time in stride(from: 0.0, to: 20, by: 0.37) {
                        #expect(abs(Windline.offset(line: line, x: x, time: time, flow: flow)) <= 0.5)
                    }
                }
            }
        }
    }

    @Test func silenceLooksLikeStillAir() {
        for x in places {
            #expect(Windline.offset(line: 2, x: x, time: 3, flow: .voice(level: 0))
                    == Windline.offset(line: 2, x: x, time: 3, flow: .still))
        }
    }

    @Test func aLouderVoiceOpensTheLines() {
        func height(_ level: Double) -> Double {
            Windline.offset(line: 6, x: 0.5, time: 0, flow: .voice(level: level))
                - Windline.offset(line: 0, x: 0.5, time: 0, flow: .voice(level: level))
        }
        #expect(height(1) != height(0))
        #expect(Windline.opacity(line: 3) > Windline.opacity(line: 0))
        #expect(Windline.opacity(line: 0) > 0)
    }

    @Test func theHistoryGlidesFromOneReadingToTheNext() {
        // A new reading looks like the old picture at first, and ends one step further left.
        let before = [0.0, 0.2, 0.8], after = [0.2, 0.8, 0.4]
        #expect(abs(Windline.level(in: after, x: 1, progress: 0) - Windline.level(in: before, x: 1, progress: 1)) < 1e-9)
        #expect(Windline.level(in: after, x: 1, progress: 1) == 0.4)
        #expect(Windline.level(in: after, x: 0, progress: 0.5) == 0.2)
        #expect(Windline.level(in: [], x: 0.5, progress: 1) == 0)
    }
}
