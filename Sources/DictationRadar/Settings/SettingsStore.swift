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
    let starPrompt: GitHubStarPrompt

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        starPrompt = GitHubStarPrompt(defaults: defaults)
        hotkeyPreference = HotkeyPreference(defaults: defaults)
        hotkeyMode = defaults.string(forKey: Keys.hotkeyMode).flatMap(HotkeyMode.init(rawValue:)) ?? .hold
        restoreClipboard = defaults.object(forKey: Keys.restoreClipboard) as? Bool ?? true
        copyOnly = defaults.bool(forKey: Keys.copyOnly)
        modelBanners = defaults.bool(forKey: Keys.modelBanners)
        upgradeAlerts = defaults.object(forKey: Keys.upgradeAlerts) as? Bool ?? true
        radarSizeLimit = RadarSizeLimit(saved: defaults.string(forKey: Keys.radarSizeLimit))
        keepHistory = defaults.object(forKey: Keys.keepHistory) as? Bool ?? true
        microphoneID = defaults.string(forKey: Keys.microphoneID)
        microphoneName = defaults.string(forKey: Keys.microphoneName)
        playSounds = defaults.bool(forKey: Keys.playSounds)
        wordForWord = defaults.bool(forKey: Keys.wordForWord)
        language = defaults.string(forKey: Keys.language) ?? DictationLanguage.standard
        handsFreeLimit = HandsFreeLimit(saved: defaults.string(forKey: Keys.handsFreeLimit))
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

    /// Leave dictated text on the clipboard without sending a keystroke.
    var copyOnly: Bool {
        didSet { defaults.set(copyOnly, forKey: Keys.copyOnly); onChange?() }
    }

    var modelBanners: Bool {
        didSet { defaults.set(modelBanners, forKey: Keys.modelBanners); onChange?() }
    }

    var lastModelBanner: String? {
        get { defaults.string(forKey: Keys.lastModelBanner) }
        set { defaults.set(newValue, forKey: Keys.lastModelBanner) }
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

    /// The chosen microphone. Nil follows the input chosen in System Settings.
    var microphoneID: String? {
        didSet { defaults.set(microphoneID, forKey: Keys.microphoneID); onChange?() }
    }

    /// Its name, to show while it isn't connected.
    var microphoneName: String? {
        didSet { defaults.set(microphoneName, forKey: Keys.microphoneName) }
    }

    /// Play a short sound when the microphone turns on and off.
    var playSounds: Bool {
        didSet { defaults.set(playSounds, forKey: Keys.playSounds); onChange?() }
    }

    /// Keep filler words such as "um", with models that can leave them out.
    var wordForWord: Bool {
        didSet { defaults.set(wordForWord, forKey: Keys.wordForWord); onChange?() }
    }

    /// The language the user speaks, as a code such as "en".
    var language: String {
        didSet { defaults.set(language, forKey: Keys.language); onChange?() }
    }

    /// How long the microphone may stay on when no key is held.
    var handsFreeLimit: HandsFreeLimit {
        didSet { defaults.set(handsFreeLimit.rawValue, forKey: Keys.handsFreeLimit); onChange?() }
    }

    /// Called after any setting changes, so running parts can pick it up.
    @ObservationIgnored var onChange: (() -> Void)?

    private enum Keys {
        static let hotkeyMode = "HotkeyMode"
        static let restoreClipboard = "RestoreClipboard"
        static let copyOnly = "CopyOnly"
        static let modelBanners = "ModelBanners"
        static let lastModelBanner = "LastModelBanner"
        static let upgradeAlerts = "UpgradeAlerts"
        static let radarSizeLimit = "RadarSizeLimit"
        static let keepHistory = "KeepHistory"
        static let microphoneID = "MicrophoneID"
        static let microphoneName = "MicrophoneName"
        static let playSounds = "PlaySounds"
        static let wordForWord = "WordForWord"
        static let language = "DictationLanguage"
        static let handsFreeLimit = "HandsFreeLimit"
    }
}
