import AppKit
import AVFoundation
import ApplicationServices
import ServiceManagement

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSMenuItemValidation {
    private var statusItem: NSStatusItem!
    /// Shown on a right click. The panel holds what is needed every day.
    private let menu = NSMenu()
    private var panel: MenuPanel?
    private let engine = TranscriptionEngine()
    private let settings = SettingsStore.shared
    private lazy var appModel = AppModel(settings: settings)
    private var controller: DictationController!
    private var models: ModelManager?
    private var radar: RadarService?
    private var binder: AppModelBinder?
    private var updater: AppUpdater?
    private let radarLine = NSMenuItem(title: "Radar: starting…", action: nil, keyEquivalent: "")
    private var alertItem: NSMenuItem?
    private let modelsItem = NSMenuItem(title: "Models", action: nil, keyEquivalent: "")
    private let loginItem = NSMenuItem(title: "Launch at Login", action: #selector(toggleLaunchAtLogin), keyEquivalent: "")

    private let statusLine = NSMenuItem(title: "Starting…", action: nil, keyEquivalent: "")
    private let modelLine = NSMenuItem(title: "Model: none", action: nil, keyEquivalent: "")
    private let timingLine = NSMenuItem(title: "Last: –", action: nil, keyEquivalent: "")
    private let accessibilityItem = NSMenuItem(title: "Grant Accessibility Access…", action: #selector(openAccessibility), keyEquivalent: "")
    private let stopItem = NSMenuItem(title: "Stop and Paste", action: #selector(stopDictation), keyEquivalent: "")
    private let cancelItem = NSMenuItem(title: "Cancel Dictation", action: #selector(cancelDictation), keyEquivalent: "")
    private var hotkeyRunning = false
    private var permissionTimer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "waveform", accessibilityDescription: "Catchwind")

        for item in [statusLine, modelLine, radarLine, timingLine] { item.isEnabled = false; menu.addItem(item) }
        for item in [stopItem, cancelItem] { item.target = self; item.isHidden = true; menu.addItem(item) }
        menu.addItem(.separator())
        menu.addItem(withTitle: "Copy Last Transcript", action: #selector(copyLastTranscript), keyEquivalent: "").target = self
        menu.addItem(modelsItem)
        accessibilityItem.target = self
        menu.addItem(accessibilityItem)
        menu.addItem(withTitle: "Show Model Folder", action: #selector(openModelFolder), keyEquivalent: "").target = self
        loginItem.target = self
        menu.addItem(loginItem)
        renderLoginItem()
        menu.addItem(.separator())
        menu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",").target = self
        updater = AppUpdater() // nil in source builds, which don't update themselves
        if let updater {
            menu.addItem(updater.menuItem)
            updater.bind(to: appModel)
        }
        menu.addItem(withTitle: "Quit Catchwind", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.delegate = self
        statusItem.button?.target = self
        statusItem.button?.action = #selector(statusItemClicked)
        statusItem.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        panel = MenuPanel(model: appModel, button: statusItem.button)

        controller = DictationController(engine: engine, settings: settings)
        appModel.levels = controller.levels
        appModel.stopDictation = { [weak self] in self?.controller.finishDictation() }
        appModel.cancelDictation = { [weak self] in self?.controller.cancelDictation() }
        appModel.open = { [weak self] in self?.openWindow(at: $0) }
        controller.beforeInsert = { [weak self] in await self?.panel?.waitForKeyboardReturn() }
        controller.onStateChange = { [weak self] state in
            // The panel takes the keyboard, and the text must go to the app behind it.
            if state != .idle { self?.panel?.close() }
            self?.render(state)
            self?.updater?.dictationChanged(isDictating: state != .idle)
        }
        controller.onTiming = { [weak self] line in
            self?.timingLine.title = "Last: \(line)"
            NSLog("DictationRadar timing: %@", line)
        }

        let settingsChanged = settings.onChange
        settings.onChange = { [weak self] in
            settingsChanged?()
            self?.settingsChanged()
        }

        ModelLocator.linkCommand()
        requestMicrophone()
        startHotkeyWhenTrusted()
        setUpModels()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        updater?.terminateReply() ?? .terminateNow
    }

    func applicationWillTerminate(_ notification: Notification) {
        controller.engine.unload()
    }

    /// Apply a change made in the Settings window to the running parts.
    private func settingsChanged() {
        controller.applySettings()
        radar?.evaluate() // upgrade alerts or the size limit may have changed
        render(lastState)
    }

    @objc private func statusItemClicked() {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            panel?.close()
            statusItem.menu = menu
            statusItem.button?.performClick(nil) // returns when the menu closes
            statusItem.menu = nil
        } else {
            panel?.toggle()
        }
    }

    func menuWillOpen(_ menu: NSMenu) {
        renderLoginItem() // Settings or System Settings may have changed it
    }

    private var lastState: DictationCoreState = .idle

    private func render(_ state: DictationCoreState) {
        lastState = state
        var isRecording = false
        if case .recording = state { isRecording = true }
        stopItem.isHidden = !isRecording
        cancelItem.isHidden = !isRecording
        appModel.dictation = switch state {
        case .idle: .ready
        case .recording: controller.isHandsFree ? .handsFree : .listening
        case .transcribing, .inserting: .transcribing
        }
        switch state {
        case .idle: statusLine.title = hotkeyRunning ? readyLine : "Needs Accessibility access"
        case .recording:
            if controller.isHandsFree {
                statusLine.title = "Hands-free: press \(settings.hotkey.label) to stop, Esc to cancel"
            } else {
                statusLine.title = settings.hotkeyMode == .toggle ? "Listening… press \(settings.hotkey.label) to stop" : "Listening…"
            }
        case .transcribing: statusLine.title = "Transcribing…"
        case .inserting: statusLine.title = "Inserting…"
        }
        let symbol: String
        if isRecording, controller.isHandsFree {
            symbol = "mic.fill" // the microphone stays on with no key held
        } else if state != .idle {
            symbol = "waveform.badge.mic"
        } else if radar?.shown != nil {
            symbol = "waveform.badge.plus" // an upgrade is waiting in the menu
        } else {
            symbol = "waveform"
        }
        statusItem.button?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Catchwind")
            ?? NSImage(systemSymbolName: "waveform", accessibilityDescription: "Catchwind")
    }

    private var readyLine: String {
        let key = settings.hotkey.label
        switch settings.hotkeyMode {
        case .hold: return "Ready: hold \(key) to dictate"
        case .toggle: return "Ready: press \(key) to start and stop dictating"
        }
    }

    private func setUpModels() {
        guard let catalog = ModelLocator.loadCatalog() else {
            modelLine.title = "Model catalog missing"
            appModel.catalogMissing = true
            showSettingsOnFirstLaunch()
            return
        }
        let manager = ModelManager(catalog: catalog, engine: engine)
        manager.onChange = { [weak self] in
            self?.renderModels()
            self?.radar?.evaluate()
        }
        manager.onMessage = { [weak self] message in self?.controller.flash(message) }
        models = manager
        modelLine.title = "Model: loading…"

        let radar = RadarService(models: manager)
        radar.onChange = { [weak self] in self?.renderRadar() }
        radar.onTry = { [weak self] candidate in
            Task { await TryCandidateFlow.run(candidate, models: manager) { self?.controller.flash($0) } }
        }
        self.radar = radar
        appModel.shortcutRecording.setHotkeySuspended = { [weak self] in self?.controller.setHotkeySuspended($0) }
        binder = AppModelBinder(model: appModel, models: manager, radar: radar, controller: controller)
        Task {
            await manager.loadActiveAtLaunch()
            radar.start()
            showSettingsOnFirstLaunch()
        }
    }

    // MARK: Settings window

    @objc private func openSettings() { openWindow(at: .general) }

    private func openWindow(at pane: SettingsPane) {
        appModel.pane = pane
        binder?.refreshAll()
        SettingsWindowController.shared.show(model: appModel)
    }

    private static let settingsShownKey = "SettingsShownOnFirstLaunch"

    /// Open the window once, the first time the app runs, so the user sees the hotkey and what is missing.
    private func showSettingsOnFirstLaunch() {
        guard !UserDefaults.standard.bool(forKey: Self.settingsShownKey) else { return }
        UserDefaults.standard.set(true, forKey: Self.settingsShownKey)
        openWindow(at: .today)
    }

    private func renderRadar() {
        guard let radar else { return }
        radarLine.title = radar.statusLine
        if let old = alertItem { menu.removeItem(old) }
        alertItem = radar.alertItem()
        if let item = alertItem {
            menu.insertItem(item, at: 0)
        }
        render(lastState)
    }

    private func renderModels() {
        guard let models else { return }
        modelsItem.submenu = models.buildMenu()
        if let active = models.activeModel, models.isLoaded(active) {
            modelLine.title = "Model: \(active.displayName)"
        } else if let active = models.activeModel {
            modelLine.title = "Model: \(active.displayName) not loaded. Pick it under Models to retry."
        } else {
            modelLine.title = "Model: not installed. Pick one under Models."
        }
    }

    private func requestMicrophone() {
        if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
            AVCaptureDevice.requestAccess(for: .audio) { _ in }
        }
    }

    /// The event tap needs Accessibility. Prompt once, then keep checking: it
    /// can be granted later, and it can be taken away while the app runs.
    private func startHotkeyWhenTrusted() {
        let prompt = "AXTrustedCheckOptionPrompt" // kAXTrustedCheckOptionPrompt, not concurrency-safe to read in Swift 6
        if AXIsProcessTrustedWithOptions([prompt: true] as CFDictionary), controller.startHotkey() {
            hotkeyGranted()
        } else {
            render(.idle)
        }
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.checkHotkey()
            }
        }
    }

    private func checkHotkey() {
        if hotkeyRunning {
            guard !AXIsProcessTrusted() || !controller.isHotkeyHealthy else { return }
            controller.stopHotkey()
            hotkeyRunning = false
            accessibilityItem.isHidden = false
            binder?.refreshSystemState()
            render(lastState)
        } else if AXIsProcessTrusted(), controller.startHotkey() {
            hotkeyGranted()
        }
    }

    private func hotkeyGranted() {
        hotkeyRunning = true
        accessibilityItem.isHidden = true
        binder?.refreshSystemState()
        render(lastState)
    }

    @objc private func stopDictation() { controller.finishDictation() }
    @objc private func cancelDictation() { controller.cancelDictation() }

    private func renderLoginItem() {
        switch SMAppService.mainApp.status {
        case .enabled: loginItem.state = .on
        case .requiresApproval: loginItem.state = .mixed // waiting in System Settings > Login Items
        default: loginItem.state = .off
        }
    }

    @objc private func toggleLaunchAtLogin() {
        do {
            if SMAppService.mainApp.status == .enabled || SMAppService.mainApp.status == .requiresApproval {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            controller.flash("Couldn't change Launch at Login")
            NSLog("DictationRadar login item: %@", String(describing: error))
        }
        renderLoginItem()
        binder?.refreshSystemState()
    }

    // MARK: History

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(copyLastTranscript) {
            return settings.keepHistory && !appModel.history.isEmpty
        }
        return true
    }

    @objc private func copyLastTranscript() {
        guard settings.keepHistory, let last = appModel.history.first else { return }
        appModel.copyHistoryItem(last.id)
        controller.flash("Copied the last transcript")
    }

    @objc private func openAccessibility() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }

    @objc private func openModelFolder() {
        let dir = ModelLocator.modelsDirectory
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        NSWorkspace.shared.open(dir)
    }
}
