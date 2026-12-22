import Foundation
import Observation
import DictationCore

/// User preferences, saved in UserDefaults. Read these, don't cache them:
/// the Settings window changes them at any time.
@MainActor
@Observable
final class SettingsStore {
    static let shared = SettingsStore()

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        hotkeyPreference = HotkeyPreference(defaults: defaults)
        hotkeyMode = defaults.string(forKey: Keys.hotkeyMode).flatMap(HotkeyMode.init(rawValue:)) ?? .hold
        restoreClipboard = defaults.object(forKey: Keys.restoreClipboard) as? Bool ?? true
        upgradeAlerts = defaults.object(forKey: Keys.upgradeAlerts) as? Bool ?? true
        radarSizeLimit = RadarSizeLimit(saved: defaults.string(forKey: Keys.radarSizeLimit))
        keepHistory = defaults.object(forKey: Keys.keepHistory) as? Bool ?? true
    }

    /// The dictation key, plus the last custom shortcut. Change it with
    /// `select` and `reset`.
    var hotkeyPreference: HotkeyPreference {
        didSet { hotkeyPreference.save(to: defaults); onChange?() }
    }

    var hotkey: Hotkey { hotkeyPreference.hotkey }

    var hotkeyMode: HotkeyMode {
        didSet { defaults.set(hotkeyMode.rawValue, forKey: Keys.hotkeyMode); onChange?() }
    }

    /// Put the user's clipboard back after a paste.
    var restoreClipboard: Bool {
        didSet { defaults.set(restoreClipboard, forKey: Keys.restoreClipboard); onChange?() }
    }

    /// Show "better model available" suggestions. The radar still checks when off.
    var upgradeAlerts: Bool {
        didSet { defaults.set(upgradeAlerts, forKey: Keys.upgradeAlerts); onChange?() }
    }

    /// The largest model download the radar may suggest.
    var radarSizeLimit: RadarSizeLimit {
        didSet { defaults.set(radarSizeLimit.rawValue, forKey: Keys.radarSizeLimit); onChange?() }
    }

    /// Keep a short local history of transcripts. Turning it off clears it.
    var keepHistory: Bool {
        didSet { defaults.set(keepHistory, forKey: Keys.keepHistory); onChange?() }
    }

    /// Called after any setting changes, so running parts can pick it up.
    @ObservationIgnored var onChange: (() -> Void)?

    private enum Keys {
        static let hotkeyMode = "HotkeyMode"
        static let restoreClipboard = "RestoreClipboard"
        static let upgradeAlerts = "UpgradeAlerts"
        static let radarSizeLimit = "RadarSizeLimit"
        static let keepHistory = "KeepHistory"
    }
}
