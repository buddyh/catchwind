import AppKit
import DictationCore

/// Owns the catalog and the model store, loads the active model into the
/// engine, and builds the Models submenu.
@MainActor
final class ModelManager: NSObject {
    let catalog: RuntimeCatalog
    let store: ModelStore
    private let engine: TranscriptionEngine
    private var downloading: [String: Double] = [:]
    private var busy = false

    /// Called whenever the menu or the loaded model should be redrawn.
    var onChange: (() -> Void)?
    /// Called with a short message for the user.
    var onMessage: ((String) -> Void)?

    init(catalog: RuntimeCatalog, engine: TranscriptionEngine) {
        self.catalog = catalog
        self.engine = engine
        self.store = ModelStore(directory: ModelLocator.modelsDirectory, downloader: URLSessionDownloader())
    }

    var activeModel: CatalogModel? { store.selection.activeID.flatMap(catalog.model(id:)) }
    var previousModel: CatalogModel? { store.selection.previousID.flatMap(catalog.model(id:)) }

    /// On launch: adopt a default model copied in by hand, then load the active one.
    func loadActiveAtLaunch() async {
        if store.selection.activeID == nil, let fallback = catalog.model(id: ModelLocator.defaultModelID) {
            if !store.isInstalled(fallback),
               FileManager.default.fileExists(atPath: store.fileURL(for: fallback).path) {
                let store = self.store
                try? await Task.detached { try store.adoptExisting(fallback) }.value
            }
            if store.isInstalled(fallback) { try? store.activate(fallback) }
        }
        guard let model = activeModel, store.isInstalled(model) else {
            onChange?()
            return
        }
        do {
            try await engine.load(path: store.fileURL(for: model).path)
        } catch {
            onMessage?("\(model.displayName) failed to load")
        }
        onChange?()
    }

    // MARK: Actions

    /// Download if needed, load into the engine, then make it active.
    /// The engine keeps the old model if the new one fails to load.
    func select(_ model: CatalogModel) async {
        guard !busy else { return }
        busy = true
        defer { busy = false; onChange?() }
        do {
            if !store.isInstalled(model) {
                downloading[model.id] = 0
                onChange?()
                try await store.install(model) { [weak self] fraction in
                    Task { @MainActor in
                        self?.downloading[model.id] = fraction
                        self?.onChange?()
                    }
                }
                downloading[model.id] = nil
            }
            try await engine.load(path: store.fileURL(for: model).path)
            try store.activate(model)
            onMessage?("Switched to \(model.displayName)")
        } catch {
            downloading[model.id] = nil
            onMessage?((error as? LocalizedError)?.errorDescription ?? "Couldn't switch to \(model.displayName)")
        }
    }

    func revert() async {
        guard !busy, let previous = previousModel, store.isInstalled(previous) else { return }
        busy = true
        defer { busy = false; onChange?() }
        do {
            try await engine.load(path: store.fileURL(for: previous).path)
            try store.revert()
            onMessage?("Back to \(previous.displayName)")
        } catch {
            onMessage?("Couldn't go back to \(previous.displayName)")
        }
    }

    // MARK: Menu

    func buildMenu() -> NSMenu {
        let menu = NSMenu()
        let activeID = store.selection.activeID
        for model in catalog.models {
            let size = ByteCountFormatter.string(fromByteCount: model.bytes, countStyle: .file)
            let title: String
            if let fraction = downloading[model.id] {
                title = "\(model.displayName) — downloading \(Int(fraction * 100))%"
            } else if store.isInstalled(model) {
                title = "\(model.displayName) — \(size)"
            } else {
                title = "\(model.displayName) — download \(size)"
            }
            let item = NSMenuItem(title: title, action: #selector(menuSelect(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = model.id
            item.state = model.id == activeID ? .on : .off
            item.isEnabled = !busy
            item.toolTip = "\(model.quant), \(model.license). Pinned revision \(model.revision.prefix(8))."
            menu.addItem(item)
        }
        menu.addItem(.separator())
        let revert = NSMenuItem(title: previousModel.map { "Revert to \($0.displayName)" } ?? "Revert to Previous Model",
                                action: #selector(menuRevert), keyEquivalent: "")
        revert.target = self
        revert.isEnabled = !busy && previousModel.map(store.isInstalled) == true
        menu.addItem(revert)
        return menu
    }

    @objc private func menuSelect(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String, let model = catalog.model(id: id),
              model.id != store.selection.activeID else { return }
        Task { await select(model) }
    }

    @objc private func menuRevert() {
        Task { await revert() }
    }
}
