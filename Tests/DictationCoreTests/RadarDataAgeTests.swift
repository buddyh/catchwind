import Foundation
import Testing
@testable import DictationCore

@Suite struct RadarDataAgeTests {
    let checked = "2026-12-01T07:17:00Z"
    let older = "2026-11-01T00:00:00Z"
    let checkedDate = Date(timeIntervalSince1970: 1_796_109_420) // the same moment as `checked`
    let day: TimeInterval = 86400

    @Test func warnsOnlyAfterFourteenDays() {
        #expect(RadarDataAge(checkedAt: checked, generatedAt: older, now: checkedDate) == .current(days: 0))
        #expect(RadarDataAge(checkedAt: checked, generatedAt: older, now: checkedDate + 14 * day) == .current(days: 14))
        #expect(RadarDataAge(checkedAt: checked, generatedAt: older, now: checkedDate + 14 * day + 1) == .old(days: 14))
        #expect(RadarDataAge(checkedAt: checked, generatedAt: older, now: checkedDate + 30 * day) == .old(days: 30))
    }

    @Test func missingOrBadCheckedAtFallsBackToGeneratedAt() {
        for bad in [nil, "", "yesterday", "2026-13-45T00:00:00Z", "2026-12-01"] as [String?] {
            #expect(RadarDataAge(checkedAt: bad, generatedAt: checked, now: checkedDate + 20 * day) == .old(days: 20))
        }
    }

    @Test func smallClockDifferenceIsCurrent() {
        #expect(RadarDataAge(checkedAt: checked, generatedAt: older, now: checkedDate - 3600) == .current(days: 0))
        #expect(RadarDataAge(checkedAt: checked, generatedAt: older, now: checkedDate - day) == .current(days: 0))
    }

    @Test func futureDatesAreNotTrusted() {
        // checkedAt is a year ahead, so generatedAt decides.
        #expect(RadarDataAge(checkedAt: "2027-12-01T07:17:00Z", generatedAt: checked,
                             now: checkedDate + 20 * day) == .old(days: 20))
        #expect(RadarDataAge(checkedAt: checked, generatedAt: checked, now: checkedDate - day - 1) == .unknown)
    }

    @Test func noUsableDateIsUnknown() {
        let age = RadarDataAge(checkedAt: nil, generatedAt: "soon", now: checkedDate)
        #expect(age == .unknown)
        #expect(age.needsWarning)
    }

    @Test func menuNeverSaysUpToDateWithOldData() {
        #expect(RadarDataAge.current(days: 3).menuStatus(checked: true, refreshOK: true) == "up to date")
        #expect(RadarDataAge.current(days: 3).menuStatus(checked: true, refreshOK: false)
            == "update check failed, using saved data")
        #expect(RadarDataAge.old(days: 20).menuStatus(checked: true, refreshOK: true) == "data is 20 days old")
        #expect(RadarDataAge.old(days: 20).menuStatus(checked: true, refreshOK: false)
            == "update check failed, data is 20 days old")
        #expect(RadarDataAge.unknown.menuStatus(checked: true, refreshOK: true) == "data age unknown")
        #expect(RadarDataAge.current(days: 0).menuStatus(checked: false, refreshOK: false) == "not checked yet")
    }

    @Test func checkedAtIsOptionalInTheManifest() throws {
        var json = try #require(try JSONSerialization.jsonObject(with: fixtureManifestData()) as? [String: Any])
        json["checkedAt"] = nil
        #expect(try RadarManifest.decode(JSONSerialization.data(withJSONObject: json)).checkedAt == nil)
        json["checkedAt"] = checked
        #expect(try RadarManifest.decode(JSONSerialization.data(withJSONObject: json)).checkedAt == checked)
    }
}
