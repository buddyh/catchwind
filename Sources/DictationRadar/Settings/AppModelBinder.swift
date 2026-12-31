import AppKit
import AVFoundation
import ApplicationServices
import DictationCore
import ServiceManagement

/// Connects an `AppModel` to the running app: fills in its actions and keeps
/// its state current from `ModelManager`, `RadarService`, the dictation
/// controller and system state (permissions, Launch at Login).
///
/// It adds to the existing `onChange` and `onTiming` callbacks instead of
/// replacing them, so the menu keeps updating too.
@MainActor
final class AppModelBinder {
    let model: AppModel
    // Internal, not private, so the extension files below can use them.
    let models: ModelManager
    let radar: RadarService
    let controller: DictationController
    private var activationObserver: NSObjectProtocol?
    private var microphoneObservers: [NSObjectProtocol] = []
    private var askedForAccessibility = false

    private enum SystemSettingsURL {
        static let microphone = "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone"
        static let accessibility = "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
        static let loginItems = "x-apple.systempreferences:com.apple.LoginItems-Settings.extension"
    }

    init(model: AppModel, models: ModelManager, radar: RadarService, controller: DictationController) {
        self.model = model
        self.models = models
        self.radar = radar
        self.controller = controller
        chainCallbacks()
        bindActions()
        bindLeaderboard()
        bindVocabulary()
        bindHistory()
        bindVoice()
        // Permissions change in System Settings; re-read them when the user comes back.
        activationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.refreshSystemState()
                self?.updateVocabulary() // an editor or an agent may have changed the file
            }
        }
        for name in [AVCaptureDevice.wasConnectedNotification, AVCaptureDevice.wasDisconnectedNotification] {
            microphoneObservers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.updateMicrophones() }
            })
        }
        model.cameFromLegacyApp = LegacyMigration.cameFromLegacyApp(.standard)
        refreshAll()
    }

    // MARK: Updates

    private func updateMicrophones() { setIfChanged(\.microphones, Microphones.all()) }

    /// Re-read everything the Settings window shows.
    func refreshAll() {
        updateModels()
        updateRadar()
        updateLeaderboard()
        updateVocabulary()
        updateMicrophones()
        refreshSystemState()
    }

    private func chainCallbacks() {
        let modelsChanged = models.onChange
        models.onChange = { [weak self] in
            modelsChanged?()
            self?.updateModels()
            self?.updateRadar() // the active model changes what the radar suggests
            self?.updateLeaderboard()
        }
        let radarChanged = radar.onChange
        radar.onChange = { [weak self] in
            radarChanged?()
            self?.updateRadar()
            self?.updateModels() // a new manifest brings new WER figures
            self?.updateLeaderboard()
        }
        let timing = controller.onTiming
        controller.onTiming = { [weak self] line in
            timing?(line)
            self?.model.lastTiming = line
        }
    }

    private func updateLanguages() {
        var codes = Set(models.catalog.models.flatMap(\.languages))
        codes.formUnion(controller.engine.languages)
        codes.insert(model.settings.language)
        setIfChanged(\.languages, codes.sorted { DictationLanguage.name($0) < DictationLanguage.name($1) })
        setIfChanged(\.detectsLanguage, models.activeModel?.detectsLanguage == true)
        let used = DictationLanguage.resolve(model.settings.language, modelLanguages: controller.engine.languages)
        setIfChanged(\.languageFallback, used == model.settings.language ? nil : used)
    }

    private func updateModels() {
        let activeID = models.activeModel?.id
        setIfChanged(\.modelAvailabilityMessage, models.availabilityMessage)
        let rows = models.catalog.models.map { m -> AppModel.ModelRow in
            AppModel.ModelRow(
                id: m.id,
                displayName: m.displayName,
                detail: m.detailLine(),
                sizeText: ByteCountFormatter.string(fromByteCount: m.bytes, countStyle: .file),
                status: status(of: m, activeID: activeID),
                isDefault: m.id == ModelLocator.defaultModelID,
                averageWER: radar.averageWER(forRuntimeID: m.id),
                isLocal: m.isLocal
            )
        }
        setIfChanged(\.models, rows)
        let downloading = models.catalog.models.contains { models.downloadFraction(for: $0.id) != nil }
        setIfChanged(\.canChangeModel, !models.isBusy && !models.isTesting && !downloading)
        let preparing = models.preparingModel.map { file in
            let firstUse = file.backend == .phonon ? " The first setup can take a minute or two." : ""
            let active = models.activeModel.flatMap { models.isLoaded($0) ? $0 : nil }
            let current = active.map { " You can keep dictating with \($0.displayName)." } ?? ""
            return "Preparing \(file.displayName)…" + firstUse + current
        }
        setIfChanged(\.preparationMessage, preparing)
        updateLanguages()
        setIfChanged(\.previousModelName, models.revertTarget?.displayName)
    }

    private func status(of m: CatalogModel, activeID: String?) -> AppModel.ModelStatus {
        if let fraction = models.downloadFraction(for: m.id) { return .downloading(fraction) }
        if m.id == activeID, models.store.isInstalled(m) { return models.isLoaded(m) ? .active : .activeNotLoaded }
        return models.store.isInstalled(m) ? .installed : .notInstalled
    }

    static func figures(for c: RadarCandidate) -> [AppModel.Figure] {
        let accuracy = abs(c.gain) < 0.005
            ? AppModel.Figure(value: "Same", unit: nil, caption: "average WER")
            : AppModel.Figure(value: String(format: "%.2f", abs(c.gain)), unit: "points",
                              caption: c.gain > 0 ? "lower word error rate" : "higher word error rate")
        switch c.reason {
        case .moreAccurate:
            return [accuracy, .init(value: "\(c.setWins) of \(c.setCount)", unit: nil, caption: "test sets won")]
        case .faster:
            return [.init(value: String(format: "%.1f", c.timesFaster ?? 1), unit: "times", caption: "as fast on a Mac"), accuracy]
        case .smaller:
            let saved = ByteCountFormatter.string(fromByteCount: c.bytesSaved, countStyle: .file)
            return [.init(value: saved, unit: nil, caption: "less disk space"), accuracy]
        }
    }

    private func updateRadar() {
        setIfChanged(\.leaderboardVersion, radar.leaderboardVersion)
        setIfChanged(\.radarLastChecked, radar.lastChecked)
        setIfChanged(\.radarLastSynced, radar.lastSynced)
        setIfChanged(\.radarLastCheckOK, radar.lastRefreshOK)
        setIfChanged(\.radarChecking, radar.checking)
        setIfChanged(\.radarDataAge, radar.dataAge)
        setIfChanged(\.waitingOnRuntimeCount, radar.waitingCount)
        setIfChanged(\.activeModelUnscored, radar.activeModelUnscored)
        setIfChanged(\.overSizeLimit, radar.overSizeLimit.map {
            AppModel.OversizedModel(displayName: $0.displayName,
                                    sizeText: ByteCountFormatter.string(fromByteCount: $0.bytes, countStyle: .file))
        })

        let suggestion = radar.shown.map { c in
            AppModel.Suggestion(
                modelID: c.model.id,
                displayName: c.model.displayName,
                kind: c.kindOfModel,
                figures: Self.figures(for: c),
                summary: c.reason == .moreAccurate
                    ? "fewer word errors on \(c.setWins) of \(c.setCount) benchmarks."
                    : c.comparison(with: models.activeModel?.displayName ?? "your model"),
                sizeText: ByteCountFormatter.string(fromByteCount: c.model.bytes, countStyle: .file)
            )
        }
        setIfChanged(\.suggestion, suggestion)

        let dismissed = radar.dismissedKeys.map { key -> AppModel.DismissedSuggestion in
            let id = AlertPacer.modelID(fromKey: key)
            let name = models.catalog.model(id: id)?.displayName ?? radar.displayName(forRuntimeID: id) ?? id
            return AppModel.DismissedSuggestion(id: key, displayName: name)
        }
        setIfChanged(\.dismissed, dismissed)
    }

    /// Permissions and Launch at Login. These change outside the app.
    func refreshSystemState() {
        let mic: AppModel.Permission = switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: .granted
        case .notDetermined: .notAsked
        default: .denied // denied or restricted
        }
        setIfChanged(\.microphone, mic)
        // Accessibility has no "not asked" state the app can read.
        setIfChanged(\.accessibility, AXIsProcessTrusted() ? .granted : .denied)

        let login = SMAppService.mainApp.status
        setIfChanged(\.launchAtLogin, login == .enabled || login == .requiresApproval)
        setIfChanged(\.launchAtLoginNeedsApproval, login == .requiresApproval)
    }

    /// Assign only real changes, so observing views don't redraw for nothing.
    private func setIfChanged<T: Equatable>(_ keyPath: ReferenceWritableKeyPath<AppModel, T>, _ value: T) {
        if model[keyPath: keyPath] != value { model[keyPath: keyPath] = value }
    }

    // MARK: Actions

    private func bindActions() {
        model.transcribeFile = { [weak self] url in
            guard let self, model.fileTranscript == nil else { return }
            guard !models.isBusy, !models.isTesting else {
                model.fileProblem = "Wait for the current model operation to finish, then try again."
                return
            }
            guard let active = models.activeModel, models.isLoaded(active) else {
                model.fileProblem = "Choose a working model in Models first. Files use the same model as dictation."
                return
            }
            let language = DictationLanguage.resolve(model.settings.language, modelLanguages: controller.engine.languages)
            let job = FileTranscript(url: url, modelName: active.displayName, language: language,
                                     detectsLanguage: active.detectsLanguage)
            models.transcribingFile = true
            model.fileTranscript = job
            job.start(engine: controller.engine, vocabulary: controller.vocabulary.current(),
                      wordForWord: model.settings.wordForWord) { [weak self] in
                self?.models.transcribingFile = false
                if job.state == .complete, job.paragraphs.contains(where: { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
                    self?.model.settings.starPrompt.recordTranscription()
                }
            }
        }
        model.compareModel = { [weak self] id in
            guard let self, self.model.canChangeModel, self.model.canPresentComparison, self.model.comparison == nil,
                  let candidate = self.models.catalog.model(id: id),
                  let active = self.models.activeModel, candidate.id != active.id,
                  self.models.isLoaded(active), self.models.store.isInstalled(candidate) else { return }
            self.model.importNote = nil
            self.model.comparing = true
            self.models.isTesting = true
            Task {
                defer {
                    self.model.comparing = false
                    self.models.isTesting = false
                }
                do {
                    let result = try await self.model.testModels(
                        activePath: self.models.store.fileURL(for: active).path,
                        candidatePath: self.models.store.fileURL(for: candidate).path)
                    self.model.comparison = ModelComparison(active: active, candidate: candidate, result: result)
                } catch is CancellationError {
                    // The app is quitting. The previous selection is untouched.
                } catch {
                    self.model.importFailed = true
                    self.model.importNote = "Couldn't finish the comparison. Your current model is still in use."
                }
            }
        }
        model.importModel = { [weak self] file in
            guard let self, self.model.canChangeModel, !self.model.importInProgress else { return }
            self.model.importNote = nil
            self.model.importInProgress = true
            Task {
                defer { self.model.importInProgress = false }
                do {
                    let added = try await self.models.addLocalModel(file)
                    self.model.importFailed = false
                    self.model.importNote = self.models.isLoaded(added)
                        ? "\(added.displayName) is already in use."
                        : "\(added.displayName) is ready. Choose Use to switch."
                } catch {
                    self.model.importFailed = true
                    self.model.importNote = (error as? ModelImportError)?.errorDescription
                        ?? "Couldn't import this file. Check that it's downloaded to this Mac and there's room for a copy."
                }
            }
        }
        model.selectModel = { [weak self] id, download in self?.selectModel(id, allowDownload: download) }
        model.acceptComparison = { [weak self] report in
            Task { @MainActor [weak self] in
                guard let self, self.model.comparison?.id == report.id,
                      report.switchBlocked(in: self.model) == nil, !self.models.isDictating() else { return }
                guard self.models.store.isInstalled(report.candidate), self.models.isLoaded(report.active) else {
                    self.updateModels()
                    return
                }
                self.model.comparison = nil
                self.model.importNote = nil
                self.model.modelSwitchError = await self.models.select(report.candidate, allowDownload: false)
            }
        }
        model.downloadModel = { [weak self] id in
            guard let self, let m = self.models.catalog.model(id: id) else { return }
            self.model.modelSwitchError = nil
            Task { self.model.modelSwitchError = await self.models.download(m) }
        }
        model.deleteModel = { [weak self] id in
            guard let self, let m = self.models.catalog.model(id: id) else { return }
            self.model.importNote = nil
            self.models.delete(m)
        }
        model.revertModel = { [weak self] in
            guard let self else { return }
            self.model.importNote = nil
            Task { self.model.modelSwitchError = await self.models.revert() }
        }
        model.showModelFolder = {
            let dir = ModelLocator.modelsDirectory
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            NSWorkspace.shared.open(dir)
        }

        model.checkRadarNow = { [weak self] in self?.radar.checkNow() }
        model.trySuggestion = { [weak self] request in self?.radar.tryShown(request) }
        model.snoozeSuggestion = { [weak self] in self?.radar.snoozeShown() }
        model.dismissSuggestion = { [weak self] in self?.radar.dismissShown() }
        model.restoreDismissed = { [weak self] key in self?.radar.restore(key: key) }

        model.setLaunchAtLogin = { [weak self] on in self?.setLaunchAtLogin(on) }
        model.requestMicrophone = { [weak self] in self?.requestMicrophone() }
        model.openMicrophoneSettings = { Self.open(SystemSettingsURL.microphone) }
        model.openAccessibilitySettings = { [weak self] in
            // Register the app in Privacy & Security only after an explicit click.
            if let self, !askedForAccessibility, !AXIsProcessTrusted() {
                askedForAccessibility = true
                _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
            } else {
                Self.open(SystemSettingsURL.accessibility)
            }
        }
        model.openLoginItemsSettings = { Self.open(SystemSettingsURL.loginItems) }

        model.refresh = { [weak self] in self?.refreshAll() }
    }

    private func selectModel(_ id: String, allowDownload: Bool) {
        guard let m = models.catalog.model(id: id) else { return }
        model.importNote = nil
        // An explicit choice can make a temporary fallback permanent.
        if m.id == models.store.selection.activeID, models.isLoaded(m) { return }
        model.modelSwitchError = nil
        Task { model.modelSwitchError = await models.select(m, allowDownload: allowDownload) }
    }

    private func setLaunchAtLogin(_ on: Bool) {
        let service = SMAppService.mainApp
        do {
            if on {
                if service.status != .enabled { try service.register() }
            } else if service.status == .enabled || service.status == .requiresApproval {
                try service.unregister()
            }
        } catch {
            controller.flash("Couldn't change Launch at Login")
            NSLog("DictationRadar login item: %@", String(describing: error))
        }
        refreshSystemState()
    }

    /// Ask once; after a denial macOS won't ask again, so open System Settings.
    private func requestMicrophone() {
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined else {
            Self.open(SystemSettingsURL.microphone)
            return
        }
        AVCaptureDevice.requestAccess(for: .audio) { [weak self] _ in
            Task { @MainActor in self?.refreshSystemState() }
        }
    }

    private static func open(_ url: String) {
        if let url = URL(string: url) { NSWorkspace.shared.open(url) }
    }
}
