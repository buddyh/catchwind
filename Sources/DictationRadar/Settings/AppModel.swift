import AppKit
import Observation
import DictationCore

/// Everything the Settings window shows and every action it can take.
///
/// CONTRACT: the SwiftUI views read only these properties and call only these
/// methods. The backend fills in the bodies marked "BACKEND" and calls
/// `refresh()` (or sets properties) whenever the underlying state changes.
@MainActor
@Observable
final class AppModel {
    // MARK: Types

    enum ModelStatus: Equatable {
        case active          // selected and loaded
        case activeNotLoaded // selected, but the engine failed to load it
        case installed       // on disk and verified, not selected
        case downloading(Double)
        case notInstalled
    }

    struct ModelRow: Identifiable, Equatable {
        let id: String
        let displayName: String
        let detail: String        // e.g. "Q8_0 · Apache-2.0 · English"
        let sizeText: String      // e.g. "528 MB"
        let status: ModelStatus
        let isDefault: Bool
        /// Leaderboard average WER, when the manifest has it. Lower is better.
        let averageWER: Double?
    }

    struct Suggestion: Equatable {
        let modelID: String
        let displayName: String
        let gain: Double       // WER points better than the active model
        let setWins: Int
        let setCount: Int
        let sizeText: String
    }

    struct DismissedSuggestion: Identifiable, Equatable {
        let id: String         // the pacer key, "<model id>@<revision>"
        let displayName: String
    }

    enum Permission: Equatable { case granted, denied, notAsked }

    // MARK: State (read by the views)

    let settings: SettingsStore

    var models: [ModelRow] = []
    /// False while a download, switch or test runs. Disable model buttons then.
    var canChangeModel = true
    var previousModelName: String?

    var leaderboardVersion: String?
    var radarLastChecked: Date?
    var radarLastCheckOK = false
    var radarChecking = false
    var suggestion: Suggestion?
    var dismissed: [DismissedSuggestion] = []
    /// Leaderboard models that beat the active one but this build can't run yet.
    var waitingOnRuntimeCount = 0

    var microphone: Permission = .notAsked
    var accessibility: Permission = .notAsked
    var launchAtLogin = false
    /// True when Launch at Login waits for approval in System Settings.
    var launchAtLoginNeedsApproval = false

    /// e.g. "3.2 s of audio in 41 ms"
    var lastTiming: String?
    var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
    }

    init(settings: SettingsStore = .shared) {
        self.settings = settings
    }

    // MARK: Actions (called by the views). BACKEND fills these in.

    /// Download if needed, then switch to the model.
    var selectModel: (String) -> Void = { _ in }
    /// Download without switching.
    var downloadModel: (String) -> Void = { _ in }
    /// Remove a model file that isn't active.
    var deleteModel: (String) -> Void = { _ in }
    var revertModel: () -> Void = {}
    var showModelFolder: () -> Void = {}

    var checkRadarNow: () -> Void = {}
    var trySuggestion: () -> Void = {}
    var snoozeSuggestion: () -> Void = {}
    var dismissSuggestion: () -> Void = {}
    var restoreDismissed: (String) -> Void = { _ in }

    var setLaunchAtLogin: (Bool) -> Void = { _ in }
    var requestMicrophone: () -> Void = {}
    var openMicrophoneSettings: () -> Void = {}
    var openAccessibilitySettings: () -> Void = {}
    var openLoginItemsSettings: () -> Void = {}

    /// Re-read permissions and model state. Called when the window opens.
    var refresh: () -> Void = {}
}
