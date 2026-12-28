import AppKit
import DictationCore
import UserNotifications

/// Menu bar suggestions work without notification permission. Ask macOS only
/// when the user explicitly requests banners, and never include spoken text.
@MainActor
final class ModelNotifications: NSObject, UNUserNotificationCenterDelegate {
    // UserNotifications raises an Objective-C exception in a bare SwiftPM executable.
    static func systemCenter(in bundle: Bundle) -> UNUserNotificationCenter? {
        guard bundle.bundleURL.pathExtension == "app",
              bundle.bundleIdentifier?.isEmpty == false else { return nil }
        return UNUserNotificationCenter.current()
    }

    private let center = systemCenter(in: .main)
    private let model: AppModel
    private let radar: RadarService
    private let id = "catchwind.model-upgrade"
    private var sending = false
    private var cleared = false
    private let bundleRequired = "Open Catchwind.app to use macOS notifications. Menu bar suggestions still work."

    init(model: AppModel, radar: RadarService) {
        self.model = model
        self.radar = radar
        super.init()
        center?.delegate = self
        model.setModelBanners = { [weak self] enabled in
            guard let self else { return }
            if enabled {
                Task { await self.request() }
            } else {
                model.settings.modelBanners = false
                model.notificationProblem = nil
                self.clear()
            }
        }
        if model.settings.modelBanners { refreshPermission() }
    }

    private func request() async {
        guard !model.requestingBanners else { return }
        guard let center else {
            model.notificationProblem = bundleRequired
            return
        }
        model.requestingBanners = true
        defer { model.requestingBanners = false }
        do {
            let allowed = try await center.requestAuthorization(options: [.alert])
            model.notificationProblem = allowed ? nil : "Allow Catchwind in System Settings → Notifications, then try again."
            model.settings.modelBanners = allowed
            update()
        } catch {
            model.notificationProblem = "Couldn’t turn on notifications. Try again in System Settings → Notifications."
        }
    }

    func refreshPermission() {
        guard model.settings.modelBanners else { return }
        guard let center else {
            model.notificationProblem = bundleRequired
            return
        }
        Task {
            let status = await center.notificationSettings().authorizationStatus
            guard model.settings.modelBanners else { return }
            model.notificationProblem = status == .denied ? "Notifications are off in System Settings → Notifications." : nil
            if status == .authorized { update() }
        }
    }

    private func clear() {
        guard !cleared else { return }
        cleared = true
        center?.removePendingNotificationRequests(withIdentifiers: [id])
        center?.removeDeliveredNotifications(withIdentifiers: [id])
    }

    func update() {
        guard let center else { return }
        let settings = model.settings
        // The launch placeholder has no candidate until the catalog is loaded.
        // Do not forget a prior delivery just because the Mac is starting up.
        if settings.modelBanners && settings.upgradeAlerts && radar.lastChecked == nil
            && radar.leaderboardVersion == nil { return }
        guard settings.modelBanners, settings.upgradeAlerts, let candidate = radar.shown else {
            // Hiding a suggestion temporarily must not reset its delivery history.
            if settings.lastModelBanner != nil || sending { clear() }
            return
        }
        let key = AlertPacer.key(candidate)
        guard !sending, key != settings.lastModelBanner, radar.canSendBanner,
              let active = radar.activeName else { return }
        sending = true
        Task {
            defer {
                sending = false
                if radar.shown != candidate || radar.activeName != active { update() }
            }
            guard await center.notificationSettings().authorizationStatus == .authorized,
                  stillShowing(candidate, active: active) else { return }
            let content = UNMutableNotificationContent()
            content.title = "\(candidate.kindOfModel) model available"
            content.body = "\(candidate.model.displayName) · \(candidate.comparison(with: active))"
            do {
                try await center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
                cleared = false
                // add() succeeded even if a file job or refresh started while waiting.
                // Only an explicit snooze may re-arm a delivered notification.
                if !radar.hasReminder(for: key) { settings.lastModelBanner = key }
                if !settings.modelBanners || !settings.upgradeAlerts || radar.shown != candidate
                    || radar.activeName != active { clear() }
            } catch {
                model.notificationProblem = "Couldn’t show a notification. You’ll still see suggestions in the menu bar."
            }
        }
    }

    private func stillShowing(_ candidate: RadarCandidate, active: String) -> Bool {
        model.settings.modelBanners && model.settings.upgradeAlerts && radar.canSendBanner
            && radar.activeName == active && radar.shown == candidate
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse) async {
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier else { return }
        await MainActor.run { model.open(.radar) }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
        willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list]
    }
}
