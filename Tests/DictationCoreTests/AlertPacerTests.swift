import Foundation
import Testing
@testable import DictationCore

@Suite struct AlertPacerTests {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    let hour: TimeInterval = 3600
    let day: TimeInterval = 86400

    func nano(revision: String = "e964315") throws -> RadarCandidate {
        var c = try #require(RadarScorer.evaluate(manifest: try loadRepoManifest(),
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

    @Test func fourteenDayCap() throws {
        var p = AlertPacer()
        let c = try nano()
        _ = p.candidateToShow(from: [c], now: t0)
        let next = p.candidateToShow(from: [c], now: t0 + 2 * day)
        let shown = try #require(next)
        p.markShown(shown, now: t0 + 2 * day)
        #expect(p.candidateToShow(from: [c], now: t0 + 15 * day) == nil)
        #expect(p.candidateToShow(from: [c], now: t0 + 16 * day) == c)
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

    @Test func stateRoundTripsThroughJSON() throws {
        var p = AlertPacer()
        let c = try nano()
        _ = p.candidateToShow(from: [c], now: t0)
        p.snooze(c, until: t0 + day)
        let data = try JSONEncoder().encode(p.state)
        #expect(try JSONDecoder().decode(AlertPacer.State.self, from: data) == p.state)
    }
}
