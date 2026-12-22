import Foundation
import Testing
@testable import DictationCore

@Suite struct AlertPacerTests {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    let hour: TimeInterval = 3600
    let day: TimeInterval = 86400

    func nano(revision: String = "e964315") throws -> RadarCandidate {
        var c = try #require(RadarScorer.evaluate(manifest: try loadFixtureManifest(),
                                                  activeRuntimeID: "parakeet-tdt-0.6b-v3").upgrades.first)
        c.model.revision = revision
        return c
    }

    @Test func holdsFor48Hours() throws {
        var p = AlertPacer()
        let c = try nano()
        #expect(p.candidateToShow(from: [c], now: t0) == nil)
        #expect(p.candidateToShow(from: [c], now: t0 + 47 * hour) == nil)
        #expect(p.candidateToShow(from: [c], now: t0 + 48 * hour) == c)
    }

    @Test func holdRestartsWhenCandidateDropsOut() throws {
        var p = AlertPacer()
        let c = try nano()
        _ = p.candidateToShow(from: [c], now: t0)
        _ = p.candidateToShow(from: [], now: t0 + 30 * hour)
        #expect(p.candidateToShow(from: [c], now: t0 + 50 * hour) == nil)
        #expect(p.candidateToShow(from: [c], now: t0 + 97 * hour) == nil)
        #expect(p.candidateToShow(from: [c], now: t0 + 98 * hour) == c)
    }

    @Test func loweringAndRestoringTheSizeLimitKeepsTheAlert() throws {
        var p = AlertPacer()
        let c = try nano()
        _ = p.candidateToShow(from: [c], now: t0)
        p.markShown(c, now: t0 + 2 * day)
        #expect(p.candidateToShow(from: [], heldBack: [c], now: t0 + 3 * day) == nil)
        #expect(p.candidateToShow(from: [c], now: t0 + 3 * day + 1) == c)
        // Once it stops qualifying for real, it is no longer the alert on screen.
        #expect(p.candidateToShow(from: [], now: t0 + 4 * day) == nil)
        #expect(p.state.shownKey == nil)
    }

    @Test func aHeldBackAlertReturnsAfterTheOneThatTookItsPlace() throws {
        var p = AlertPacer()
        let large = try nano()
        let small = try nano(revision: "f00dbab") // a different candidate key
        _ = p.candidateToShow(from: [large, small], now: t0)
        p.markShown(large, now: t0 + 2 * day)
        #expect(p.candidateToShow(from: [small], heldBack: [large], now: t0 + 3 * day) == nil)
        #expect(p.candidateToShow(from: [small], heldBack: [large], now: t0 + 16 * day) == small)
        p.markShown(small, now: t0 + 16 * day)
        #expect(p.candidateToShow(from: [large, small], now: t0 + 17 * day) == small)
        p.dismiss(small)
        #expect(p.candidateToShow(from: [large, small], now: t0 + 17 * day) == large)
    }

    @Test func theSizeLimitKeepsTheHoldAndTheSnooze() throws {
        var p = AlertPacer()
        let c = try nano()
        #expect(p.candidateToShow(from: [], heldBack: [c], now: t0) == nil)
        #expect(p.candidateToShow(from: [c], now: t0 + 2 * day) == c)
        p.snooze(c, until: t0 + 9 * day)
        _ = p.candidateToShow(from: [], heldBack: [c], now: t0 + 3 * day)
        #expect(p.candidateToShow(from: [c], now: t0 + 4 * day) == nil)
        // A snooze that ends while the model is held back still counts as a reminder.
        #expect(p.candidateToShow(from: [], heldBack: [c], now: t0 + 9 * day) == nil)
        #expect(p.candidateToShow(from: [c], now: t0 + 10 * day) == c)
    }

    @Test func fourteenDayCapBlocksOtherNewAlerts() throws {
        var p = AlertPacer()
        let c = try nano()
        let other = try nano(revision: "f00dbab") // a different candidate key
        _ = p.candidateToShow(from: [c, other], now: t0)
        let next = p.candidateToShow(from: [c, other], now: t0 + 2 * day)
        let shown = try #require(next)
        #expect(shown == c)
        p.markShown(shown, now: t0 + 2 * day)
        p.dismiss(c)
        #expect(p.candidateToShow(from: [c, other], now: t0 + 15 * day) == nil)
        #expect(p.candidateToShow(from: [c, other], now: t0 + 16 * day) == other)
    }

    @Test func snoozeExpires() throws {
        var p = AlertPacer()
        let c = try nano()
        _ = p.candidateToShow(from: [c], now: t0)
        p.snooze(c, until: t0 + 7 * day)
        #expect(p.candidateToShow(from: [c], now: t0 + 3 * day) == nil)
        #expect(p.candidateToShow(from: [c], now: t0 + 7 * day + 1) == c)
    }

    @Test func dismissalSurvivesNewManifestButNotNewRevision() throws {
        var p = AlertPacer()
        let c = try nano()
        _ = p.candidateToShow(from: [c], now: t0)
        p.dismiss(c)
        // Same artifact in a later manifest: stays dismissed.
        #expect(p.candidateToShow(from: [c], now: t0 + 30 * day) == nil)
        // A new pinned revision of the same model is a new candidate.
        let updated = try nano(revision: "f00dbab")
        #expect(p.candidateToShow(from: [updated], now: t0 + 30 * day) == nil) // its own 48 h hold
        #expect(p.candidateToShow(from: [updated], now: t0 + 32 * day) == updated)
    }

    @Test func demoSkipsHoldAndCooldown() throws {
        var p = AlertPacer()
        let c = try nano()
        p.markShown(c, now: t0)
        #expect(p.candidateToShow(from: [c], now: t0 + hour, demo: true) == c)
    }

    @Test func demoStillRespectsDismissal() throws {
        var p = AlertPacer()
        let c = try nano()
        p.dismiss(c)
        #expect(p.candidateToShow(from: [c], now: t0, demo: true) == nil)
    }

    @Test func shownAlertSurvivesRelaunchInsideCooldown() throws {
        var p = AlertPacer()
        let c = try nano()
        _ = p.candidateToShow(from: [c], now: t0)
        let next = p.candidateToShow(from: [c], now: t0 + 2 * day)
        let shown = try #require(next)
        p.markShown(shown, now: t0 + 2 * day)
        // Relaunch: only the saved state survives.
        let saved = try JSONEncoder().encode(p.state)
        var relaunched = AlertPacer(state: try JSONDecoder().decode(AlertPacer.State.self, from: saved))
        #expect(relaunched.candidateToShow(from: [c], now: t0 + 3 * day) == c)
    }

    @Test func shownAlertClearsWhenNoLongerQualifying() throws {
        var p = AlertPacer()
        let c = try nano()
        p.markShown(c, now: t0)
        #expect(p.candidateToShow(from: [], now: t0 + day) == nil)
        #expect(p.state.shownKey == nil)
    }

    @Test func expiredSnoozeComesBackInsideCooldown() throws {
        var p = AlertPacer()
        let c = try nano()
        _ = p.candidateToShow(from: [c], now: t0)
        p.markShown(c, now: t0 + 2 * day)
        p.snooze(c, until: t0 + 9 * day)
        #expect(p.candidateToShow(from: [c], now: t0 + 8 * day) == nil)
        // Day 9 is still inside the 14-day cooldown from day 2, but the user asked for a reminder.
        #expect(p.candidateToShow(from: [c], now: t0 + 9 * day + 1) == c)
    }

    @Test func snoozedCandidateThatDropsOutMustPassTheHoldAgain() throws {
        var p = AlertPacer()
        let c = try nano()
        _ = p.candidateToShow(from: [c], now: t0)
        p.markShown(c, now: t0 + 2 * day)
        p.snooze(c, until: t0 + 9 * day)
        _ = p.candidateToShow(from: [], now: t0 + 5 * day)
        #expect(p.candidateToShow(from: [c], now: t0 + 9 * day - hour) == nil)
        #expect(p.candidateToShow(from: [c], now: t0 + 9 * day + hour) == nil) // back for 2 h only
    }

    @Test func reminderDoesNotRestartCooldown() throws {
        var p = AlertPacer()
        let c = try nano()
        _ = p.candidateToShow(from: [c], now: t0)
        p.markShown(c, now: t0 + 2 * day)
        p.snooze(c, until: t0 + 9 * day)
        let again = p.candidateToShow(from: [c], now: t0 + 9 * day + 1)
        #expect(again == c)
        p.markShown(c, now: t0 + 9 * day + 1)
        #expect(p.state.lastAlertAt == t0 + 2 * day)
    }

    @Test func oldStateFileWithoutNewFieldsDecodes() throws {
        let json = #"{"firstSeen":{},"snoozedUntil":{},"dismissed":["x@1"]}"#
        let s = try JSONDecoder().decode(AlertPacer.State.self, from: Data(json.utf8))
        #expect(s.dismissed == ["x@1"])
        #expect(s.shownKey == nil)
    }

    @Test func stateRoundTripsThroughJSON() throws {
        var p = AlertPacer()
        let c = try nano()
        _ = p.candidateToShow(from: [c], now: t0)
        p.snooze(c, until: t0 + day)
        let data = try JSONEncoder().encode(p.state)
        #expect(try JSONDecoder().decode(AlertPacer.State.self, from: data) == p.state)
    }
    @Test func restoreLetsADismissedCandidateAlertAgain() throws {
        var p = AlertPacer()
        let c = try nano()
        _ = p.candidateToShow(from: [c], now: t0)
        p.dismiss(c)
        #expect(p.candidateToShow(from: [c], now: t0 + 3 * day) == nil)
        p.restore(key: AlertPacer.key(c))
        #expect(p.dismissedKeys.isEmpty)
        // Still qualifying since t0, so the hold has passed and no alert has used the cooldown.
        #expect(p.candidateToShow(from: [c], now: t0 + 3 * day) == c)
    }

    @Test func restoreOfUnknownKeyChangesNothing() throws {
        var p = AlertPacer()
        let c = try nano()
        p.dismiss(c)
        let before = p.state
        p.restore(key: "nothing@1")
        #expect(p.state == before)
    }

    @Test func dismissedKeysAreSorted() throws {
        var p = AlertPacer()
        p.dismiss(try nano(revision: "f00dbab"))
        p.dismiss(try nano(revision: "aaa1111"))
        let keys = p.dismissedKeys
        #expect(keys == keys.sorted())
        #expect(keys.count == 2)
    }

    @Test func modelIDComesFromTheKey() throws {
        let c = try nano()
        #expect(AlertPacer.modelID(fromKey: AlertPacer.key(c)) == c.model.id)
        #expect(AlertPacer.modelID(fromKey: "a@b@rev") == "a@b")
        #expect(AlertPacer.modelID(fromKey: "plain") == "plain")
    }
}
