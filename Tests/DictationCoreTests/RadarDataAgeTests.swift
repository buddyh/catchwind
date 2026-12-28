import Foundation
import Testing
@testable import DictationCore

@Suite struct RadarDataAgeTests {
    let checked = "2026-12-01T07:17:00Z"
    let older = "2026-11-01T00:00:00Z"
    let checkedDate = Date(timeIntervalSince1970: 1_796_109_420) // the same moment as `checked`
    let day: TimeInterval = 86400

    @Test func allowsOneDailyCheckWithTwelveHoursOfSlack() {
        let initial = RadarDataAge(checkedAt: checked, generatedAt: older, now: checkedDate)
        #expect(initial.verifiedAt == checkedDate)
        #expect(!initial.needsWarning)
        #expect(!RadarDataAge(checkedAt: checked, generatedAt: older, now: checkedDate + 1.5 * day).needsWarning)
        #expect(RadarDataAge(checkedAt: checked, generatedAt: older, now: checkedDate + 1.5 * day + 1).needsWarning)
    }

    @Test func aBuildDateDoesNotProveTheScoresWereVerified() {
        for bad in [nil, "", "yesterday", "2026-13-45T00:00:00Z", "2026-12-01", older] as [String?] {
            let age = RadarDataAge(checkedAt: bad, generatedAt: checked, now: checkedDate)
            #expect(age.verifiedAt == nil)
            #expect(age.needsWarning)
        }
    }

    @Test func clockSkewAndFutureDates() {
        #expect(!RadarDataAge(checkedAt: checked, generatedAt: older, now: checkedDate - 300).needsWarning)
        #expect(RadarDataAge(checkedAt: checked, generatedAt: older, now: checkedDate - 301).verifiedAt == nil)
        #expect(RadarDataAge(checkedAt: checked, generatedAt: "soon", now: checkedDate).verifiedAt == nil)
    }

    @Test func menuRequiresBothSourceAndDeviceSuccess() {
        let fresh = RadarDataAge(verifiedAt: checkedDate, now: checkedDate)
        let stale = RadarDataAge(verifiedAt: checkedDate, now: checkedDate + 3 * day)
        let unknown = RadarDataAge(verifiedAt: nil, now: checkedDate)
        #expect(fresh.menuStatus(checked: true, refreshOK: true) == "Up to date")
        #expect(fresh.menuStatus(checked: true, refreshOK: false).contains("failed"))
        #expect(stale.menuStatus(checked: true, refreshOK: true).contains("overdue"))
        #expect(stale.menuStatus(checked: true, refreshOK: false).contains("failed"))
        #expect(unknown.menuStatus(checked: true, refreshOK: true).contains("unavailable"))
        #expect(fresh.menuStatus(checked: false, refreshOK: false) == "Waiting to sync")
    }

    @Test func launchWakeRetryAndClockChange() {
        #expect(RadarCheckSchedule.due(after: nil, success: false, now: checkedDate))
        #expect(!RadarCheckSchedule.due(after: checkedDate, success: true, now: checkedDate + 21599))
        #expect(RadarCheckSchedule.due(after: checkedDate, success: true, now: checkedDate + 21600))
        #expect(!RadarCheckSchedule.due(after: checkedDate, success: false, now: checkedDate + 899))
        #expect(RadarCheckSchedule.due(after: checkedDate, success: false, now: checkedDate + 900))
        #expect(RadarCheckSchedule.due(after: checkedDate, success: true, now: checkedDate - 1))
    }

    @Test func checkedAtIsOptionalInTheManifest() throws {
        var json = try #require(try JSONSerialization.jsonObject(with: fixtureManifestData()) as? [String: Any])
        json["checkedAt"] = nil
        #expect(try RadarManifest.decode(JSONSerialization.data(withJSONObject: json)).checkedAt == nil)
        json["checkedAt"] = checked
        #expect(try RadarManifest.decode(JSONSerialization.data(withJSONObject: json)).checkedAt == checked)
    }
}
