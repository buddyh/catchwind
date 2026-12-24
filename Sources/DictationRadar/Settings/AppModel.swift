import AppKit
import Observation
import DictationCore

/// Everything the window and the menu bar panel show, and every action they can take.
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
        let kind: String       // "More accurate", "Faster" or "Smaller"
        let figures: [Figure]  // what it does better, most important first
        let summary: String    // one line on how it compares with the active model
        let sizeText: String
    }

    struct Figure: Equatable, Hashable {
        let value: String
        let unit: String?
        let caption: String
    }

    struct DismissedSuggestion: Identifiable, Equatable {
        let id: String         // the pacer key, "<model id>@<revision>"
        let displayName: String
    }

    struct OversizedModel: Equatable {
        let displayName: String
        let sizeText: String
    }

    enum Permission: Equatable { case granted, denied, notAsked }

    /// One row of the leaderboard as the Models pane shows it.
    struct LeaderboardRow: Identifiable, Equatable {
        enum Availability: Equatable {
            case inUse                  // the active model
            case runsHere(modelID: String) // in this app's catalog
            case needsAppUpdate         // open weights the engine can run once packaged
            case openWeights            // open, but not packaged for this app
            case cloudOnly              // a hosted service, never local
        }
        let id: String           // leaderboardId
        let name: String         // short display name, e.g. "parakeet-tdt-0.6b-v3"
        let maker: String?       // e.g. "nvidia"; nil for cloud services
        let rank: Int?           // position among all leaderboard rows by average WER
        let averageWER: Double
        let rtfx: Double?        // leaderboard speed, times faster than real time
        let released: Date?
        let license: String?
        let parameters: Int64?
        let downloadBytes: Int64? // the exact file this app downloads
        let publishedBytes: Int64? // the maker's own files, when there is no file for this app
        let link: URL?           // model card or service page
        let availability: Availability
    }

    struct HistoryItem: Identifiable, Equatable {
        let id: UUID
        let date: Date
        let text: String
        let audioSeconds: Double
        let modelName: String?
        let milliseconds: Double
    }

    enum Dictation: Equatable { case ready, listening, handsFree, transcribing }

    /// Something that stops dictation from working, or a better model.
    enum Notice: Hashable {
        case accessibility, microphone, noModel, catalogMissing
        case update(String)
        case modelNotLoaded(String)
        case betterModel(String)
    }

    // MARK: State (read by the views)

    /// The page the window shows.
    var pane = SettingsPane.today
    /// The transcript in the Fix a Word sheet.
    var fixing: HistoryItem?
    var dictation = Dictation.ready
    var levels = VoiceLevels()
    /// The app's own list of models can't be read, so nothing can be loaded.
    var catalogMissing = false
    /// The version of an update that is ready to install.
    var waitingUpdate: String?

    /// The most important first.
    var notices: [Notice] {
        var result: [Notice] = []
        if accessibility == .denied { result.append(.accessibility) }
        if microphone == .denied { result.append(.microphone) }
        if catalogMissing { result.append(.catalogMissing) }
        // While a model loads or downloads there is nothing to report yet.
        if canChangeModel, !models.isEmpty {
            if let failed = models.first(where: { $0.status == .activeNotLoaded }) {
                result.append(.modelNotLoaded(failed.displayName))
            } else if !models.contains(where: { $0.status == .active }) {
                result.append(.noModel)
            }
        }
        if let waitingUpdate { result.append(.update(waitingUpdate)) }
        if let suggestion { result.append(.betterModel("\(suggestion.displayName): \(suggestion.summary)")) }
        return result
    }

    let settings: SettingsStore
    /// The "press your shortcut" field in the General pane.
    let shortcutRecording = ShortcutRecording()

    var models: [ModelRow] = []
    /// False while a download, switch or test runs. Disable model buttons then.
    var canChangeModel = true
    var previousModelName: String?

    var leaderboardVersion: String?
    var radarLastChecked: Date?
    var radarLastCheckOK = false
    var radarChecking = false
    /// How old the leaderboard data itself is. Nil when there is none.
    var radarDataAge: RadarDataAge?
    var suggestion: Suggestion?
    var dismissed: [DismissedSuggestion] = []
    /// Open models that beat the active one but aren't available in this app yet.
    var waitingOnRuntimeCount = 0
    /// The leaderboard data has no scores for the active model, so the radar can't compare.
    var activeModelUnscored = false
    /// Better models that only the size limit keeps from being suggested, best first.
    var overSizeLimit: [OversizedModel] = []

    /// All leaderboard rows, best first. The view filters and limits them.
    var leaderboard: [LeaderboardRow] = []
    /// When the leaderboard data was published upstream, e.g. "15 December 2026".
    var leaderboardUpdated: String?

    var microphones: [Microphones.Device] = []
    /// Codes of the languages that at least one model in the catalog has.
    var languages: [String] = []
    /// Set when the active model doesn't have the chosen language.
    var languageFallback: String?

    var vocabulary = Vocabulary()
    /// Why the vocabulary file can't be read or changed right now.
    var vocabularyFailure: String?

    /// Newest first.
    var history: [HistoryItem] = []
    /// True when deleting the history file failed, so transcripts may still
    /// be on disk although the list is empty. The pane offers a retry.
    var historyDeleteFailed = false

    /// The sentences the user can read aloud for Download and Test.
    var voicePrompts: [String] = VoicePrompts.sentences
    /// Indexes of the prompts that have a saved recording.
    var voiceRecorded: Set<Int> = []
    /// The prompt being recorded right now.
    var voiceRecordingPrompt: Int?
    /// The prompt on screen. Kept here so it survives switching panes.
    var voicePromptIndex = 0
    /// True when the recordings folder exists, even if its index can't be read.
    var voiceHasFiles = false
    /// A short note after a recording fails, e.g. "That recording was too short."
    var voiceMessage: String?

    var microphone: Permission = .notAsked
    var accessibility: Permission = .notAsked
    /// The app ran under its old bundle ID before, so macOS asks for the permissions again.
    var cameFromLegacyApp = false
    var launchAtLogin = false
    /// True when Launch at Login waits for approval in System Settings.
    var launchAtLoginNeedsApproval = false

    /// False in builds that can't update themselves. The About pane then hides the setting.
    var updatesSupported = false
    var automaticUpdateChecks = false

    /// e.g. "3.2 s of audio in 41 ms"
    var lastTiming: String?
    var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
    }

    init(settings: SettingsStore = .shared) {
        self.settings = settings
    }

    // MARK: Actions (called by the views). BACKEND fills these in.

    /// Show the window at a page.
    var open: (SettingsPane) -> Void = { _ in }
    var stopDictation: () -> Void = {}
    var cancelDictation: () -> Void = {}
    /// Nil in builds that can't update themselves.
    var checkForUpdates: (() -> Void)?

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

    /// Start recording the prompt at this index. Stop saves it.
    var startVoiceRecording: (Int) -> Void = { _ in }
    var stopVoiceRecording: () -> Void = {}
    /// Delete every recording and the folder.
    var deleteVoiceRecordings: () -> Void = {}

    /// Add a word and its misheard forms. Returns why it couldn't be added, or nil.
    var addWord: (String, [String]) -> String? = { _, _ in nil }
    var removeWord: (String) -> Void = { _ in }
    var openVocabularyFile: () -> Void = {}
    var copyAgentInstructions: () -> Void = {}

    var copyHistoryItem: (UUID) -> Void = { _ in }
    var deleteHistoryItem: (UUID) -> Void = { _ in }
    var clearHistory: () -> Void = {}
    /// Open a leaderboard row's model card or service page.
    var openLeaderboardLink: (String) -> Void = { _ in }

    var setLaunchAtLogin: (Bool) -> Void = { _ in }
    var setAutomaticUpdateChecks: (Bool) -> Void = { _ in }
    var requestMicrophone: () -> Void = {}
    var openMicrophoneSettings: () -> Void = {}
    var openAccessibilitySettings: () -> Void = {}
    var openLoginItemsSettings: () -> Void = {}

    /// Re-read permissions and model state. Called when the window opens.
    var refresh: () -> Void = {}
}
