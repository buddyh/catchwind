import DictationCore
import Foundation
import Testing
@testable import DictationRadar

@MainActor @Suite struct LeaderboardSyncTests {
    @Test func unbundledRunsNeverInitializeTheSystemNotificationCenter() {
        #expect(ModelNotifications.systemCenter(in: Bundle(for: ModelNotifications.self)) == nil)
    }

    @Test func publicationVerificationAndSyncAreIndependent() throws {
        let name = "Catchwind.SyncTests.\(UUID())"
        let prefs = try #require(UserDefaults(suiteName: name))
        defer { prefs.removePersistentDomain(forName: name) }
        let model = AppModel(settings: SettingsStore(defaults: prefs))
        let now = Date()
        model.leaderboardVersion = "1"
        model.leaderboardUpdated = "23 December 2026"
        model.radarDataAge = .init(verifiedAt: now - 120, now: now)
        func status(_ date: Date) -> LeaderboardSyncStatus { LeaderboardSyncStatus(model: model, now: date) }
        #expect(!status(now).title.contains("latest"))
        model.radarLastCheckOK = true
        model.radarLastChecked = now
        #expect(status(now).title.contains("latest Open ASR"))
        #expect(status(now).source.contains("23"))
        #expect(status(now).source.contains("verified"))
        #expect(status(now).device.contains("just now"))
        #expect(!status(now).warning)
        #expect(status(now + 36 * 3600).warning)
        #expect(status(now + 36 * 3600).title.contains("overdue"))
        model.radarLastCheckOK = false
        #expect(status(now).warning)
        #expect(status(now).title.contains("saved"))
        #expect(!status(now).title.contains("latest"))
        #expect(status(now).device.contains("15 minutes"))
        model.radarChecking = true
        #expect(status(now).title.contains("Checking"))
        #expect(!status(now).warning)
        model.radarChecking = false
        model.radarDataAge = nil
        model.radarLastCheckOK = true
        #expect(status(now).title.contains("unavailable"))
        model.leaderboardVersion = nil
        #expect(status(now).title.contains("unavailable"))
    }

    @Test func bannersAreOptInAndSuppressedAcrossLaunches() throws {
        let name = "Catchwind.BannerTests.\(UUID())"
        let prefs = try #require(UserDefaults(suiteName: name))
        defer { prefs.removePersistentDomain(forName: name) }
        let first = SettingsStore(defaults: prefs)
        #expect(first.upgradeAlerts)
        #expect(!first.modelBanners)
        first.modelBanners = true
        first.lastModelBanner = "nano@revision"
        let next = SettingsStore(defaults: prefs)
        #expect(next.modelBanners)
        #expect(next.lastModelBanner == "nano@revision")
        next.lastModelBanner = nil
        #expect(first.lastModelBanner == nil)
    }
}
