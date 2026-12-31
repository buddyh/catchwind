import AppKit
import DictationCore

/// Owns the catalog and the model store, loads the active model into the
/// engine, and builds the Models submenu.
@MainActor
final class ModelManager: NSObject {
    private(set) var catalog: RuntimeCatalog
    private var reviewed: RuntimeCatalog
    let store: ModelStore
    private let engine: TranscriptionEngine
    private var downloading: [String: Double] = [:]
    /// Used only when the saved selection belongs to an unavailable backend.
    /// Keep it out of selection.json so the full build can still restore the user's choice.
    private(set) var temporaryModel: CatalogModel?
    /// A download can finish after the user has started a new dictation.
    var isDictating: () -> Bool = { false }
    private(set) var isSwitching = false
    private(set) var preparingModel: CatalogModel? {
        didSet { onChange?() }
    }
    private var busy = false {
        didSet { if busy != oldValue { onChange?() } }
    }
    /// True while "Download and Test" runs. Model switches wait until it ends,
    /// so the timings and the alert describe the models actually in use.
    var isTesting = false {
        didSet { onChange?() }
    }
    var transcribingFile = false {
        didSet { onChange?() }
    }

    /// Returns false, and tells the user why, when a model change can't start now.
    private func canChangeModel() -> Bool {
        if transcribingFile {
            onMessage?("Finish or stop the file transcription first")
            return false
        }
        if isTesting {
            onMessage?("Finish the model test first")
            return false
        }
        if busy {
            onMessage?("A model change is already in progress")
            return false
        }
        return true
    }

    /// Called whenever the menu or the loaded model should be redrawn.
    var onChange: (() -> Void)?
    /// Called with a short message for the user.
    var onMessage: ((String) -> Void)?

    init(catalog: RuntimeCatalog, engine: TranscriptionEngine, directory: URL = ModelLocator.modelsDirectory,
         downloader: any ModelDownloading = URLSessionDownloader()) {
        let store = ModelStore(directory: directory, downloader: downloader)
        self.store = store
        self.reviewed = catalog
        self.catalog = store.includingImports(catalog)
        self.engine = engine
    }

    /// Only extend the list in place. Keep imports, active selection and any
    /// in-flight download or comparison tied to their original definitions.
    func extendCatalog(_ next: RuntimeCatalog) {
        guard next != reviewed, reviewed.models.allSatisfy(next.models.contains) else { return }
        reviewed = next
        catalog = store.includingImports(next)
        onChange?()
    }

    /// True while a download, switch or revert runs.
    var isBusy: Bool { busy || transcribingFile }

    /// Download progress from 0 to 1, or nil when the model isn't downloading.
    func downloadFraction(for id: String) -> Double? { downloading[id] }

    /// The previous model, when its file is still on disk to go back to.
    var revertTarget: CatalogModel? {
        previousModel.flatMap { store.isInstalled($0) || store.hasUnverifiedFile($0) ? $0 : nil }
    }

    /// True when "Revert" can run now.
    var canRevert: Bool { !isBusy && !isTesting && !isDictating() && revertTarget != nil }

    // A refresh can restore a missing definition while the fallback is
    // dictating. Only a successful switch changes the loaded recognizer.
    var activeModel: CatalogModel? { temporaryModel ?? store.selection.activeID.flatMap(catalog.model(id:)) }

    var previousModel: CatalogModel? {
        guard temporaryModel == nil, !savedModelUnavailable else { return nil }
        return store.selection.previousID.flatMap(catalog.model(id:))
    }

    var savedModelUnavailable: Bool {
        guard let id = store.selection.activeID else { return false }
        return catalog.model(id: id) == nil
    }

    var availabilityMessage: String? {
        if let temporaryModel, let saved = store.selection.activeID.flatMap(catalog.model(id:)) {
            return "Using \(temporaryModel.displayName) for now. \(saved.displayName) is back in the catalog. Select it to switch."
        }
        guard savedModelUnavailable else { return nil }
        let explanation = "Your saved model can’t run in this copy of Catchwind."
        guard let temporaryModel else { return explanation + " Pick a model below or choose Show in Finder to see your files." }
        return explanation + " Using \(temporaryModel.displayName) for now. Your saved choice hasn’t changed."
    }

    private func loadTemporaryModel() async {
        let previous = store.selection.previousID.flatMap(catalog.model(id:))
        let fallback = catalog.model(id: ModelLocator.defaultModelID)
        let candidates = [fallback, previous?.id == fallback?.id ? nil : previous]
        for model in candidates.compactMap({ $0 }) {
            try? await reverifyIfNeeded(model)
            guard store.isInstalled(model) else { continue }
            if model.assets != nil { preparingModel = model }
            defer { preparingModel = nil }
            do {
                try await engine.load(path: store.fileURL(for: model).path)
                temporaryModel = model
                onMessage?("Using \(model.displayName) for now. Your saved model is unavailable.")
                return
            } catch { continue }
        }
    }

    /// On launch: verify any file copied in by hand, pick a default if nothing
    /// is active yet, then load the active model.
    func loadActiveAtLaunch() async {
        // Hold the busy flag so a switch or delete can't run while launch
        // verifies and loads, and launch can't load over a newer choice.
        busy = true
        defer { busy = false; onChange?() }
        if savedModelUnavailable {
            await loadTemporaryModel()
            return
        }
        if store.selection.activeID == nil, let fallback = catalog.model(id: ModelLocator.defaultModelID) {
            try? await reverifyIfNeeded(fallback)
            if store.isInstalled(fallback) { try? store.activate(fallback) }
        }
        guard let model = activeModel else { return }
        do {
            try await reverifyIfNeeded(model)
        } catch {
            onMessage?(error.localizedDescription)
            return
        }
        if store.isInstalled(model) {
            if model.assets != nil { preparingModel = model }
            defer { preparingModel = nil }
            do {
                try await engine.load(path: store.fileURL(for: model).path)
            } catch {
                onMessage?("\(model.displayName) failed to load")
            }
        }
    }

    /// Hash a file that exists but isn't verified (copied in, or changed since install).
    private func reverifyIfNeeded(_ model: CatalogModel) async throws {
        guard store.hasUnverifiedFile(model) else { return }
        let store = self.store
        do {
            try await Task.detached { try store.adoptExisting(model) }.value
        } catch {
            // A fresh GGUF can replace an invalid file. A package directory
            // can contain the user's own files, so stop before trying it again.
            if model.assets != nil { throw error }
        }
    }

    /// True when this model's verified file is what the engine has loaded.
    func isLoaded(_ model: CatalogModel) -> Bool {
        store.isInstalled(model) && engine.loadedPath == store.fileURL(for: model).path
    }

    // MARK: Actions

    /// A successful test makes the model available. Switching is always a separate decision.
    func addLocalModel(_ source: URL) async throws -> CatalogModel {
        guard canChangeModel() else { throw CancellationError() }
        busy = true
        defer { busy = false }
        let (store, catalog) = (self.store, self.catalog)
        let imported = try await Task.detached(priority: .userInitiated) {
            try store.importModel(from: source, catalog: catalog, probe: ModelProbe.check)
        }.value
        self.catalog = store.includingImports(reviewed)
        return imported
    }

    /// Download or re-verify if needed, make it active, then load it. If the
    /// load fails, the store and the engine both go back to the old model.
    /// Return a failure for windows that keep it visible after the brief menu bar message.
    @discardableResult
    func select(_ model: CatalogModel, allowDownload: Bool = true,
                requiredLanguage: (@MainActor () -> String)? = nil) async -> String? {
        guard canChangeModel() else { return "Finish the current task before switching models." }
        guard !isDictating() else {
            let message = "Finish dictating before switching models."
            onMessage?(message)
            return message
        }
        busy = true
        defer { busy = false; onChange?() }
        do {
            try await reverifyIfNeeded(model)
            if !store.isInstalled(model) {
                guard !model.isLocal else { throw ModelImportError.missing }
                guard allowDownload else { throw ModelStoreError.notInstalled(model.displayName) }
                downloading[model.id] = 0
                onChange?()
                try await store.install(model) { [weak self] fraction in
                    Task { @MainActor in self?.downloadProgress(model.id, fraction) }
                }
                downloading[model.id] = nil
            }
            guard canSwitchNow() else { return "Finish dictating, then choose Use." }
            let prepared = try await preparePackage(model)
            guard canSwitchNow() else { return "Finish dictating, then choose Use." }
            // The user can change languages while the file downloads or is
            // verified. Keep the file, but don't replace their working model.
            if let language = requiredLanguage?(), !model.languages.contains(language) {
                let message = "\(model.displayName) is saved on this Mac but doesn’t support \(DictationLanguage.name(language)). Your model hasn’t changed."
                onMessage?(message)
                return message
            }
            try await switchTo(model, prepared: prepared) { try self.store.activate(model) }
            onMessage?("Switched to \(model.displayName)")
            return nil
        } catch {
            downloading[model.id] = nil
            let message: String
            if error is URLError {
                message = "Couldn't download \(model.displayName). Check your connection and try again."
            } else {
                message = (error as? LocalizedError)?.errorDescription ?? "Couldn't switch to \(model.displayName)."
            }
            onMessage?(message)
            return message
        }
    }

    /// Download (or re-verify) a model without switching to it, for the local test.
    func prepare(_ model: CatalogModel, allowDownload: Bool) async throws {
        guard !isBusy else { throw CancellationError() }
        busy = true
        defer { busy = false; onChange?() }
        try await reverifyIfNeeded(model)
        if store.isInstalled(model) { return }
        guard allowDownload else { throw ModelStoreError.notInstalled(model.displayName) }
        downloading[model.id] = 0
        onChange?()
        defer { downloading[model.id] = nil }
        try await store.install(model) { [weak self] fraction in
            Task { @MainActor in self?.downloadProgress(model.id, fraction) }
        }
    }

    /// Download a model without switching to it, telling the user how it went.
    @discardableResult
    func download(_ model: CatalogModel) async -> String? {
        guard canChangeModel() else { return "Finish the current task before downloading a model." }
        if store.isInstalled(model) { return nil }
        do {
            try await prepare(model, allowDownload: true)
            onMessage?("Downloaded \(model.displayName)")
            return nil
        } catch {
            let message = (error as? LocalizedError)?.errorDescription ?? "Couldn't download \(model.displayName)"
            onMessage?(message)
            return message
        }
    }

    /// Delete a model's file. Refused for the active model and while another
    /// model change or a test runs.
    func delete(_ model: CatalogModel) {
        guard canChangeModel() else { return }
        if model.id == store.selection.activeID || engine.loadedPath == store.fileURL(for: model).path {
            onMessage?("Switch to another model before deleting \(model.displayName)")
            return
        }
        do {
            try store.remove(model)
            if model.isLocal { catalog = store.includingImports(reviewed) }
            onMessage?("Deleted \(model.displayName)")
        } catch {
            onMessage?((error as? LocalizedError)?.errorDescription ?? "Couldn't delete \(model.displayName)")
        }
        onChange?()
    }

    @discardableResult
    func revert() async -> String? {
        guard let previous = previousModel, canChangeModel() else { return nil }
        busy = true
        defer { busy = false; onChange?() }
        do {
            try await reverifyIfNeeded(previous)
            guard canSwitchNow() else { return nil }
            let prepared = try await preparePackage(previous)
            guard canSwitchNow() else { return nil }
            try await switchTo(previous, prepared: prepared) { try self.store.revert() }
            onMessage?("Back to \(previous.displayName)")
            return nil
        } catch {
            let message = (error as? LocalizedError)?.errorDescription ?? "Couldn't go back to \(previous.displayName)"
            onMessage?(message)
            return message
        }
    }

    private func canSwitchNow() -> Bool {
        guard !isDictating() else {
            onMessage?("Finish dictating, then switch models in Catchwind")
            return false
        }
        return true
    }

    private func preparePackage(_ model: CatalogModel) async throws -> TranscriptionEngine.Prepared? {
        guard model.assets != nil else { return nil }
        guard store.isInstalled(model) else { throw ModelStoreError.notInstalled(model.displayName) }
        preparingModel = model
        defer { preparingModel = nil }
        return try await TranscriptionEngine.prepare(path: store.fileURL(for: model).path)
    }

    /// Record the new selection first, then load. A failed load restores the
    /// old selection, so the menu never names a model the engine isn't running.
    private func switchTo(_ model: CatalogModel, prepared: TranscriptionEngine.Prepared?,
                          select: () throws -> Void) async throws {
        guard store.isInstalled(model) else { throw ModelStoreError.notInstalled(model.id) }
        isSwitching = true
        defer { isSwitching = false }
        let before = store.selection
        if let temporaryModel {
            try store.restoreSelection(activeID: model.id, previousID: model.id == temporaryModel.id ? nil : temporaryModel.id)
        } else {
            try select()
        }
        do {
            if let prepared {
                await engine.activate(prepared)
            } else {
                try await engine.load(path: store.fileURL(for: model).path)
            }
            temporaryModel = nil
        } catch {
            try? store.restoreSelection(activeID: before.activeID, previousID: before.previousID)
            throw error
        }
    }

    /// Redraw only when the whole percent changes, and never after the download ended.
    private func downloadProgress(_ id: String, _ fraction: Double) {
        guard let old = downloading[id], Int(fraction * 100) != Int(old * 100) else { return }
        downloading[id] = fraction
        onChange?()
    }

    // MARK: Menu

    /// A file can disappear between opening the menu and choosing a model.
    /// Only an item that explicitly offered a download may start one.
    struct MenuSelection {
        let id: String
        let allowDownload: Bool
    }

    func buildMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false // honor isEnabled while busy or testing
        let activeID = activeModel?.id
        for model in catalog.models {
            let size = ByteCountFormatter.string(fromByteCount: model.bytes, countStyle: .file)
            let installed = store.isInstalled(model)
            let title: String
            if let fraction = downloading[model.id] {
                title = "\(model.displayName) — downloading \(Int(fraction * 100))%"
            } else if installed {
                title = "\(model.displayName) — \(size)"
            } else if model.isLocal {
                title = "\(model.displayName) — import again in Models"
            } else {
                title = "\(model.displayName) — download and use \(size)"
            }
            let item = NSMenuItem(title: title, action: #selector(menuSelect(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = MenuSelection(id: model.id, allowDownload: !installed && !model.isLocal)
            item.state = model.id == activeID && isLoaded(model) ? .on : .off
            item.isEnabled = !isBusy && !isTesting && !isDictating() && (!model.isLocal || installed)
            item.toolTip = model.isLocal
                ? "Imported copy · SHA-256 \(model.sha256.prefix(12))"
                : "\(model.quant), \(model.license). Pinned revision \(model.revision.prefix(8))."
            menu.addItem(item)
        }
        menu.addItem(.separator())
        let revert = NSMenuItem(title: previousModel.map { "Revert to \($0.displayName)" } ?? "Revert to Previous Model",
                                action: #selector(menuRevert), keyEquivalent: "")
        revert.target = self
        revert.isEnabled = canRevert
        menu.addItem(revert)
        return menu
    }

    @objc private func menuSelect(_ sender: NSMenuItem) {
        guard sender.isEnabled, let choice = sender.representedObject as? MenuSelection,
              let model = catalog.model(id: choice.id),
              !(model.id == store.selection.activeID && isLoaded(model)) else { return }
        Task { await select(model, allowDownload: choice.allowDownload) }
    }

    @objc private func menuRevert() {
        Task { await revert() }
    }
}
