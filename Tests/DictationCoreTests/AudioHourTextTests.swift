import Testing
@testable import DictationCore

@Suite("Leaderboard speed as time for an hour of audio")
struct AudioHourTextTests {
    @Test(arguments: [
        (83.23, "43 s"), (1717.06, "2.1 s"), (8717.57, "0.4 s"), (20471.62, "0.2 s"),
        (360.0, "10 s"), (361.9, "9.9 s"), (40.2, "90 s"), (30.0, "2 min"), (1.0, "60 min"), (100_000.0, "under 0.1 s"),
    ])
    func time(rtfx: Double, expected: String) {
        #expect(AudioHourText.time(rtfx: rtfx) == expected)
    }

    @Test(arguments: [0, -5, .nan, .infinity, 1e-300])
    func brokenSpeedHasNoTime(rtfx: Double) {
        #expect(AudioHourText.time(rtfx: rtfx) == nil)
    }
}
