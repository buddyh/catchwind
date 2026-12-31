import AppKit
import DictationCore

/// Keeps the radar manifest fresh and decides whether to show an upgrade.
///
/// The app ships radar/v1.json. It refreshes from `DRRadarURL` (Info.plist)
/// with If-None-Match, caches the result, and falls back to the bundled copy
/// whenever the fetch fails, e.g. offline or while the repo is private.
@MainActor
final class RadarService: NSObject {
    private let models: ModelManager
    private let settings: SettingsStore
    private var pacer: AlertPacer
    private var manifest: RadarManifest?
    /// The manifest with every file in the catalog, for scoring.
    private var scored: RadarManifest?
    private(set) var lastChecked: Date?
    private(set) var lastRefreshOK = false
    /// True while a refresh is in flight.
    private(set) var checking = false {
        didSet { if checking != oldValue { onChange?() } }
    }
    private var timer: Timer?
    private(set) var lastSynced: Date?
    /// The upgrade on screen. Always nil while upgrade alerts are off in Settings.
    private(set) var shown: RadarCandidate?
    // A refresh can finish during a file transcription or a provisional model switch.
    // Keep the menu usable, but wait for a full evaluation before sending a banner.
    private var evaluatedForBanner = false
    private var applyingCatalog = false
    var canSendBanner: Bool {
        evaluatedForBanner && !checking && !models.isBusy && lastRefreshOK && dataAge?.needsWarning == false
    }
    private(set) var waitingCount = 0
    /// The leaderboard data has no complete scores for the active model, so nothing can be compared.
    private(set) var activeModelUnscored = false
    /// Better models this build can run that only the size limit keeps from being suggested.
    private(set) var overSizeLimit: [CatalogModel] = []

    var activeName: String? { models.activeModel?.displayName }
    var leaderboardVersion: String? { manifest?.source.leaderboardVersion }
    /// Every leaderboard entry in the current manifest, in manifest order.
    private(set) var manifestEntries: [RadarManifest.Entry] = []
    var leaderboardDatasets: [String] { manifest?.datasets ?? [] }
    /// When the leaderboard data was published upstream, e.g. "15 December 2026".
    var leaderboardUpdated: String? { manifest?.source.lastUpdated }
    /// How long ago the daily job last checked the leaderboard.
    var dataAge: RadarDataAge? { manifest.map { RadarDataAge(manifest: $0, now: Date()) } }
    /// Keys ("<model id>@<revision>") the user said not to suggest again.
    var dismissedKeys: [String] { pacer.dismissedKeys }

    func hasReminder(for key: String) -> Bool { pacer.state.snoozedUntil[key] != nil }

    /// Leaderboard average WER for a runtime model ID, when the manifest has it.
    func averageWER(forRuntimeID id: String) -> Double? {
        scored?.entry(runtimeID: id)?.averageWER
    }

    /// The manifest's name for a runtime model ID, for models the catalog doesn't list.
    func displayName(forRuntimeID id: String) -> String? {
        scored?.entry(runtimeID: id)?.runtime?.displayName
    }

    /// Called when the menu should be redrawn.
    var onChange: (() -> Void)?
    /// A local test may only fetch files if the action offered a download.
    var onTry: ((RadarCandidate, _ allowDownload: Bool) -> Void)?

    private static var dir: URL { ModelLocator.supportDirectory.appendingPathComponent("Radar", isDirectory: true) }
    private static var cacheURL: URL { dir.appendingPathComponent("v1.json") }
    private static var etagURL: URL { dir.appendingPathComponent("v1.etag") }
    private static var pacerURL: URL { dir.appendingPathComponent("alerts.json") }

    /// Demo mode skips the 48 h hold and 14-day cooldown so the alert can be seen on day one.
    static var demo: Bool {
        ProcessInfo.processInfo.environment["DICTATION_RADAR_DEMO"] == "1"
            || UserDefaults.standard.bool(forKey: "RadarDemo")
    }

    init(models: ModelManager, settings: SettingsStore = .shared) {
        self.models = models
        self.settings = settings
        let saved = (try? Data(contentsOf: Self.pacerURL)).flatMap { try? JSONDecoder().decode(AlertPacer.State.self, from: $0) }
        self.pacer = AlertPacer(state: saved ?? .init())
        super.init()
        try? FileManager.default.createDirectory(at: Self.dir, withIntermediateDirectories: true)
    }

    func start() {
        reloadManifest()
        checkNow()
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(checkIfDue),
            name: NSWorkspace.didWakeNotification, object: nil)
    }

    @objc private func checkIfDue() {
        guard !checking else { return }
        if RadarCheckSchedule.due(after: lastChecked, success: lastRefreshOK, now: Date()) {
            checkNow()
        }
    }

    private func scheduleCheck() {
        timer?.invalidate()
        let interval = lastRefreshOK ? RadarCheckSchedule.normal : RadarCheckSchedule.retry
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.checkNow() }
        }
        timer?.tolerance = 60
    }

    /// Refresh the manifest now, with `checking` true until it ends. Does
    /// nothing while a check is already running.
    func checkNow() {
        guard !checking else { return }
        timer?.invalidate()
        checking = true
        Task {
            await refresh()
            checking = false
            scheduleCheck()
        }
    }

    // MARK: Manifest

    private func reloadManifest() {
        let bundled = Bundle.main.url(forResource: "radar-v1", withExtension: "json").flatMap { try? Data(contentsOf: $0) }
            ?? (try? Data(contentsOf: URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("radar/v1.json")))
        manifest = ManifestSource.choose(bundled: bundled, fetched: try? Data(contentsOf: Self.cacheURL),
                                         retaining: manifest)
        let definitions = ModelLocator.loadBundledCatalog()
        manifestEntries = manifest?.linkingPackages(from: models.catalog, bundled: definitions).models ?? []
        scored = manifest?.addingVariants(from: models.catalog, bundled: definitions)
        evaluate()
    }

    private var refreshURL: URL? {
        (Bundle.main.object(forInfoDictionaryKey: "DRRadarURL") as? String).flatMap(URL.init(string:))
    }

    func refresh() async {
        // Always re-evaluate: holds and cooldowns end with time, not only on new data.
        defer {
            lastChecked = Date()
            if lastRefreshOK { lastSynced = lastChecked }
            reloadManifest()
        }
        guard let url = refreshURL else { lastRefreshOK = false; return }
        async let additions = refreshCatalog(beside: url)
        await refreshScores(from: url)
        if let catalog = await additions {
            // The synchronous model change callback still sees the previous scores.
            // Let reloadManifest above evaluate once both inputs are current.
            applyingCatalog = true
            models.extendCatalog(catalog)
            applyingCatalog = false
        }
    }

    private func refreshCatalog(beside url: URL) async -> RuntimeCatalog? {
        guard let bundled = ModelLocator.loadBundledCatalog() else { return nil }
        do { return try await CatalogFeed.live.refresh(beside: url, bundled: bundled) }
        catch {
            NSLog("Catchwind retained the previous download catalog (%@)", String(describing: type(of: error)))
            return nil
        }
    }

    private func refreshScores(from url: URL) async {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        // Only ask for "not modified" when the cached copy is actually usable.
        let cache = try? Data(contentsOf: Self.cacheURL)
        if let cached = ManifestSource.choose(bundled: nil, fetched: cache), cached == manifest,
           RadarDataAge(manifest: cached, now: Date()).verifiedAt != nil,
           let etag = try? String(contentsOf: Self.etagURL, encoding: .utf8), !etag.isEmpty {
            request.setValue(etag, forHTTPHeaderField: "If-None-Match")
        }
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse else { lastRefreshOK = false; return }
        if http.statusCode == 304 {
            lastRefreshOK = request.value(forHTTPHeaderField: "If-None-Match") != nil
            return
        }
        guard http.statusCode == 200, ManifestSource.acceptsRefresh(data, current: manifest,
            cache: try? Data(contentsOf: Self.cacheURL), now: Date()) else {
            NSLog("DictationRadar radar refresh: HTTP %d, keeping the current manifest", http.statusCode)
            lastRefreshOK = false
            return
        }
        try? FileManager.default.removeItem(at: Self.etagURL)
        do {
            try data.write(to: Self.cacheURL, options: .atomic)
            if let etag = http.value(forHTTPHeaderField: "ETag") {
                try? etag.write(to: Self.etagURL, atomically: true, encoding: .utf8)
            }
        } catch {
            NSLog("DictationRadar radar cache write failed: %@", String(describing: error))
            lastRefreshOK = false
            return
        }
        lastRefreshOK = true
    }

    // MARK: Evaluation

    /// Re-run the scorer and pacer, e.g. after the active model changes.
    func evaluate() {
        evaluatedForBanner = false
        guard !applyingCatalog else { return }
        // During a switch the selection is provisional and may roll back.
        // ModelManager calls onChange when it ends, which evaluates again.
        var policy = RadarPolicy(sizeLimit: settings.radarSizeLimit)
        policy.language = settings.language // a model must have the language the user speaks
        guard !models.isBusy else {
            // Still honor turning alerts off or lowering the limit right away; the full evaluation follows.
            if let shown, !settings.upgradeAlerts || (shown.model.bytes > policy.maxBytes && shown.bytesSaved <= 0) {
                self.shown = nil
                onChange?()
            }
            return
        }
        activeModelUnscored = false
        guard let scored, let active = models.activeModel else {
            shown = nil
            overSizeLimit = []
            onChange?()
            return
        }
        guard RadarScorer.canCompare(manifest: scored, activeRuntimeID: active.id) else {
            // Leave the pacer alone, so holds, snoozes and the alert return with the scores.
            activeModelUnscored = true
            shown = nil
            overSizeLimit = []
            waitingCount = 0
            onChange?()
            return
        }
        let result = RadarScorer.evaluate(manifest: scored, activeRuntimeID: active.id,
                                          speeds: models.catalog.macSpeeds ?? .init(), policy: policy)
        // Only suggest files present in the current verified catalog.
        let inCatalog = { (c: RadarCandidate) in self.models.catalog.model(id: c.model.id) == c.model }
        let runnable = result.upgrades.filter(inCatalog)
        // Dismissed models aren't held back by size alone.
        let tooLarge = result.overSizeLimit.filter(inCatalog)
        overSizeLimit = tooLarge
            .filter { !pacer.state.dismissed.contains(AlertPacer.key($0)) }
            .map(\.model)
        waitingCount = result.waitingOnRuntime.count + result.upgrades.count - runnable.count
        let before = pacer.state
        let next = pacer.candidateToShow(from: runnable, heldBack: tooLarge, now: Date(), demo: Self.demo)
        if let next, pacer.state.shownKey != AlertPacer.key(next) {
            NSLog("DictationRadar radar: suggesting %@ (%@, WER gain %.2f)", next.model.id, next.kindOfModel, next.gain)
        }
        // With alerts off, keep tracking candidates but put nothing on screen,
        // so no cooldown is spent on an alert the user never saw.
        let visible = settings.upgradeAlerts ? next : nil
        if let visible { pacer.markShown(visible, now: Date()) }
        shown = visible
        evaluatedForBanner = true
        if pacer.state != before { savePacer() }
        onChange?()
    }

    private func savePacer() {
        if let data = try? JSONEncoder().encode(pacer.state) { try? data.write(to: Self.pacerURL, options: .atomic) }
    }

    // MARK: Menu

    var statusLine: String {
        if checking { return "Checking Open ASR scores…" }
        guard let dataAge else { return "Open ASR · No saved scores" }
        let status = dataAge.menuStatus(checked: lastChecked != nil, refreshOK: lastRefreshOK)
        return "Open ASR · \(status)"
    }

    /// The top-of-menu item for a suggested upgrade, or nil when there is none.
    func alertItem() -> NSMenuItem? {
        guard let c = shown, let active = models.activeModel else { return nil }
        let size = ByteCountFormatter.string(fromByteCount: c.model.bytes, countStyle: .file)
        let installed = models.store.isInstalled(c.model)
        let request = RadarTestRequest(modelID: c.model.id, installed: installed)
        let item = NSMenuItem(title: "\(c.kindOfModel) model available: \(c.model.displayName)", action: nil, keyEquivalent: "")
        item.image = NSImage(systemSymbolName: "arrow.up.circle", accessibilityDescription: nil)
        let sub = NSMenu()
        sub.autoenablesItems = false
        let detail = "\(c.comparison(with: active.displayName)) \(size) \(installed ? "on disk" : "download")."
        let info = NSMenuItem(title: detail, action: nil, keyEquivalent: "")
        info.isEnabled = false
        sub.addItem(info)
        let source = NSMenuItem(title: "Reference figures from the catalog and Open ASR Leaderboard.", action: nil, keyEquivalent: "")
        source.isEnabled = false
        sub.addItem(source)
        sub.addItem(.separator())
        for (title, action) in [(request.title + "…", #selector(tryCandidate(_:))),
                                ("Remind Me in a Week", #selector(snooze)),
                                ("Don't Suggest This Model", #selector(dismiss))] {
            let i = NSMenuItem(title: title, action: action, keyEquivalent: "")
            i.target = self
            if action == #selector(tryCandidate(_:)) {
                i.representedObject = request
                if models.isTesting {
                    i.title = "Testing on this Mac…"
                    i.isEnabled = false
                }
            }
            sub.addItem(i)
        }
        item.submenu = sub
        return item
    }

    @objc private func tryCandidate(_ sender: NSMenuItem) {
        guard let request = sender.representedObject as? RadarTestRequest else { return }
        tryShown(request)
    }
    @objc private func snooze() { snoozeShown() }
    @objc private func dismiss() { dismissShown() }

    // MARK: Actions on the current suggestion

    /// Ignore an action for a suggestion that has since been replaced.
    func tryShown(_ request: RadarTestRequest) {
        guard let c = shown, c.model.id == request.modelID else { return }
        onTry?(c, request.allowDownload)
    }

    /// Hide the suggestion for a week.
    func snoozeShown() {
        guard let c = shown else { return }
        pacer.snooze(c, until: Date().addingTimeInterval(7 * 24 * 3600))
        shown = nil
        savePacer()
        onChange?()
        // Withdraw the delivered banner first. Only an explicit reminder may repeat it.
        if settings.lastModelBanner == AlertPacer.key(c) { settings.lastModelBanner = nil }
    }

    /// Never suggest this model revision again (until restored).
    func dismissShown() {
        guard let c = shown else { return }
        pacer.dismiss(c)
        shown = nil
        savePacer()
        onChange?()
    }

    /// Undo "Don't Suggest This Model" for a key from `dismissedKeys`.
    func restore(key: String) {
        pacer.restore(key: key)
        savePacer()
        evaluate()
    }
}
