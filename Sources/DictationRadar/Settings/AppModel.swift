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
        var isLocal = false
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

    /// A ranked model family, joined to the exact local or downloadable catalog file.
    struct LeaderboardRow: Identifiable, Equatable {
        let id: String
        let averageWER: Double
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
        case setup, accessibility, microphone, noModel, catalogMissing
        case update(String)
        case modelNotLoaded(String)
        case betterModel(String)
    }

    // MARK: State (read by the views)

    /// The page the window shows.
    var pane = SettingsPane.today
    /// The transcript in the Fix a Word sheet.
    var fixing: HistoryItem?
    var fileTranscript: FileTranscript? {
        didSet { filePresenceChanged(fileTranscript != nil) }
    }
    @ObservationIgnored var filePresenceChanged: (Bool) -> Void = { _ in }
    var fileProblem: String?
    var transcribeFile: (URL) -> Void = { _ in }
    var dictation = Dictation.ready
    var levels = VoiceLevels()
    /// The app's own list of models can't be read, so nothing can be loaded.
    var catalogMissing = false
    /// The version of an update that is ready to install.
    var waitingUpdate: String?

    /// The most important first.
    var notices: [Notice] {
        var result: [Notice] = []
        if catalogMissing { result.append(.catalogMissing) }
        // While a model loads or downloads there is nothing to report yet.
        if canChangeModel, !models.isEmpty {
            if let failed = models.first(where: { $0.status == .activeNotLoaded }) {
                result.append(.modelNotLoaded(failed.displayName))
            } else if !models.contains(where: { $0.status == .active }) {
                result.append(.noModel)
            }
        }
        if microphone == .notAsked || (microphone != .granted && accessibility != .granted) {
            result.append(.setup)
        } else if accessibility != .granted {
            result.append(.accessibility)
        } else if microphone != .granted {
            result.append(.microphone)
        }
        if let waitingUpdate { result.append(.update(waitingUpdate)) }
        if let suggestion { result.append(.betterModel("\(suggestion.displayName): \(suggestion.summary)")) }
        return result
    }

    var readyToDictate: Bool {
        microphone == .granted && accessibility == .granted && models.contains { $0.status == .active }
    }

    let settings: SettingsStore
    /// The "press your shortcut" field in the General pane.
    let shortcutRecording = ShortcutRecording()

    var models: [ModelRow] = [] {
        didSet {
            if radarTestError != nil,
               oldValue.first(where: { $0.status == .active })?.id != models.first(where: { $0.status == .active })?.id {
                radarTestError = nil
            }
        }
    }
    /// False while a download, switch or test runs. Disable model buttons then.
    var canChangeModel = true
    var preparationMessage: String?
    var modelAvailabilityMessage: String?
    var modelSwitchError: String?
    var switchingModelID: String?
    var chooseLeaderboardModel: (_ id: String, _ allowDownload: Bool) -> Void = { _, _ in }
    var previousModelName: String?
    var importInProgress = false
    var importNote: String?
    var importFailed = false
    var comparing = false
    var comparison: ModelComparison?
    /// Only the local inference phase needs to finish before process exit.
    @ObservationIgnored private(set) var comparisonTask: Task<ABTester.Result, Error>? {
        didSet { comparisonActivityChanged(comparisonTask != nil) }
    }
    @ObservationIgnored var comparisonActivityChanged: (Bool) -> Void = { _ in }

    func testModels(activePath: String, candidatePath: String,
                    voice: VoiceSampleStore = ABTester.voiceStore) async throws -> ABTester.Result {
        guard comparisonTask == nil else { throw CancellationError() }
        let task = Task { try await ABTester.run(activePath: activePath, candidatePath: candidatePath, voice: voice) }
        comparisonTask = task
        defer { comparisonTask = nil }
        return try await task.value
    }

    var leaderboardVersion: String?
    var radarLastChecked: Date?
    var radarLastSynced: Date?
    var notificationProblem: String?
    var requestingBanners = false
    var setModelBanners: (Bool) -> Void = { _ in }
    var radarLastCheckOK = false
    var radarChecking = false
    var radarTesting: CatalogModel?
    var radarTestError: String?
    /// How old the leaderboard data itself is. Nil when there is none.
    var radarDataAge: RadarDataAge?
    var suggestion: Suggestion? {
        didSet {
            if oldValue?.modelID != suggestion?.modelID { radarTestError = nil }
        }
    }
    var dismissed: [DismissedSuggestion] = []
    /// Open models that beat the active one but aren't available in this app yet.
    var waitingOnRuntimeCount = 0
    /// The leaderboard data has no scores for the active model, so the radar can't compare.
    var activeModelUnscored = false
    /// Better models that only the size limit keeps from being suggested, best first.
    var overSizeLimit: [OversizedModel] = []

    /// Compatible benchmark entries for the selected language, lowest error rate first.
    var leaderboard: [LeaderboardRow] = []
    /// When the leaderboard data was published upstream, e.g. "15 December 2026".
    var leaderboardUpdated: String?

    var microphones: [Microphones.Device] = []
    /// Codes of the languages that at least one model in the catalog has.
    var languages: [String] = []
    /// Set when the active model doesn't have the chosen language.
    var languageFallback: String?
    var detectsLanguage = false
    var languageLabel: String {
        detectsLanguage ? "Auto-detect" : DictationLanguage.name(languageFallback ?? settings.language)
    }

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
    var canStartVoiceSample: Bool {
        canChangeModel && !comparing && comparison == nil && voiceRecordingPrompt == nil && dictation == .ready
    }
    var canPresentComparison: Bool { fixing == nil && fileTranscript == nil && voiceRecordingPrompt == nil }

    /// A finished test stays pending while the user is typing or dictating elsewhere.
    func pendingComparisonID(windowIsKey: Bool) -> UUID? {
        guard windowIsKey, canPresentComparison, dictation == .ready else { return nil }
        return comparison?.id
    }

    /// The comparison can take focus from its parent. A different sheet,
    /// including a correction opened from the menu, still takes precedence.
    func presentedComparison(_ id: UUID?) -> ModelComparison? {
        guard canPresentComparison, comparison?.id == id else { return nil }
        return comparison
    }

    func dismissComparison(_ id: UUID?) {
        guard presentedComparison(id) != nil else { return }
        comparison = nil
    }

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
    var selectModel: (String, Bool) -> Void = { _, _ in }
    /// Recheck both models and any new work before dismissing the result.
    var acceptComparison: (ModelComparison) -> Void = { _ in }
    var importModel: (URL) -> Void = { _ in }
    var compareModel: (String) -> Void = { _ in }
    /// Download without switching.
    var downloadModel: (String) -> Void = { _ in }
    /// Remove a model file that isn't active.
    var deleteModel: (String) -> Void = { _ in }
    var revertModel: () -> Void = {}
    var showModelFolder: () -> Void = {}

    var checkRadarNow: () -> Void = {}
    var trySuggestion: (RadarTestRequest) -> Void = { _ in }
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

    var setLaunchAtLogin: (Bool) -> Void = { _ in }
    var setAutomaticUpdateChecks: (Bool) -> Void = { _ in }
    var requestMicrophone: () -> Void = {}
    var openMicrophoneSettings: () -> Void = {}
    var openAccessibilitySettings: () -> Void = {}
    var openLoginItemsSettings: () -> Void = {}

    /// Re-read permissions and model state. Called when the window opens.
    var refresh: () -> Void = {}
}
