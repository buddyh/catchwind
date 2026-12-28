import AppKit
import ApplicationServices
import DictationCore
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
    private var modelNotifications: ModelNotifications?
    private var binder: AppModelBinder?
    private var updater: AppUpdater?
    private var applicationMenu: ApplicationMenu?
    private let radarLine = NSMenuItem(title: "Checking leaderboard…", action: nil, keyEquivalent: "")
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
    private var menuPasteTarget: FocusSnapshot?
    private var permissionTimer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "waveform", accessibilityDescription: "Catchwind")

        for item in [statusLine, modelLine, radarLine, timingLine] { item.isEnabled = false; menu.addItem(item) }
        for item in [stopItem, cancelItem] { item.target = self; item.isHidden = true; menu.addItem(item) }
        menu.addItem(.separator())
        menu.addItem(withTitle: "Copy Last Transcript", action: #selector(copyLastTranscript), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Paste Last Transcript", action: #selector(pasteLastTranscript), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Transcribe File…", action: #selector(transcribeFile), keyEquivalent: "").target = self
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
        applicationMenu = ApplicationMenu(model: appModel, updateItem: updater?.applicationItem)
        applicationMenu?.install(on: NSApp)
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
        startHotkeyWhenTrusted()
        setUpModels()
        showWindowOnLaunch()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if updater?.terminateReply() == .terminateLater { return .terminateLater }
        guard lastState == .idle else {
            controller.flash("Catchwind stayed open to finish dictating.")
            return .terminateCancel
        }
        if appModel.voiceRecordingPrompt != nil { appModel.stopVoiceRecording() }
        if let test = appModel.comparisonTask {
            // Metal must release the test model before process teardown. Cancellation
            // ends the test at the next clip boundary, including a warm-up run.
            test.cancel()
            Task { @MainActor in
                _ = await test.result
                sender.reply(toApplicationShouldTerminate: true)
            }
            return .terminateLater
        }
        guard let job = appModel.fileTranscript, job.running || job.hasUnsavedEdits else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = job.running ? "Stop transcribing and quit?" : "Discard your edits and quit?"
        alert.informativeText = "This file transcript is not saved in History. The original recording will stay intact."
        alert.addButton(withTitle: job.running ? "Keep Transcribing" : "Keep Editing")
        alert.addButton(withTitle: job.running ? "Stop and Quit" : "Discard and Quit").hasDestructiveAction = true
        guard alert.runModal() == .alertSecondButtonReturn else {
            SettingsWindowController.shared.show(model: appModel)
            return .terminateCancel
        }
        guard job.running else { return .terminateNow }
        Task { @MainActor in
            await job.stopAndWait()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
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
            if lastState == .idle, settings.keepHistory, !appModel.history.isEmpty {
                menuPasteTarget = controller.menuPasteTarget()
            }
            defer { menuPasteTarget = nil }
            statusItem.menu = menu
            statusItem.button?.performClick(nil) // returns when the menu closes
            statusItem.menu = nil
        } else {
            panel?.toggle()
        }
    }

    func menuWillOpen(_ menu: NSMenu) {
        renderLoginItem() // Settings or System Settings may have changed it
        binder?.refreshSystemState()
        renderModels()
        renderRadar() // Re-check downloaded files that may have changed in Finder.
    }

    private var lastState: DictationCoreState = .idle

    private func render(_ state: DictationCoreState) {
        lastState = state
        var isRecording = false
        if case .recording = state { isRecording = true }
        stopItem.isHidden = !isRecording
        stopItem.title = settings.copyOnly ? "Stop and Copy" : "Stop and Paste"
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
        guard engine.loadedPath != nil else { return "Choose a speech model in Models" }
        guard appModel.microphone == .granted else { return "Allow the microphone in Permissions" }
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
            return
        }
        let manager = ModelManager(catalog: catalog, engine: engine)
        manager.isDictating = { [weak self] in self?.lastState != .idle || self?.appModel.voiceRecordingPrompt != nil }
        controller.isSwitchingModels = { [weak manager] in manager?.isSwitching == true }
        manager.onChange = { [weak self] in
            self?.renderModels()
            self?.radar?.evaluate()
        }
        manager.onMessage = { [weak self] message in self?.controller.flash(message) }
        models = manager
        modelLine.title = "Model: loading…"

        let radar = RadarService(models: manager)
        radar.onChange = { [weak self] in self?.renderRadar() }
        radar.onTry = { [weak self] candidate, allowDownload in
            guard let self else { return }
            Task {
                await TryCandidateFlow.run(candidate, models: manager, model: self.appModel,
                                           allowDownload: allowDownload)
            }
        }
        self.radar = radar
        modelNotifications = ModelNotifications(model: appModel, radar: radar)
        appModel.shortcutRecording.setHotkeySuspended = { [weak self] in self?.controller.setHotkeySuspended($0) }
        binder = AppModelBinder(model: appModel, models: manager, radar: radar, controller: controller)
        Task {
            await manager.loadActiveAtLaunch()
            radar.start()
        }
    }

    // MARK: Settings window

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // Clicking the Dock icon or opening the running app in Finder must also
        // restore an existing sheet, without navigating away from the user's work.
        if let modal = sender.modalWindow {
            modal.makeKeyAndOrderFront(nil)
        } else if lastState == .idle {
            panel?.close()
            SettingsWindowController.shared.show(model: appModel)
        }
        return false
    }

    @objc private func openSettings() { openWindow(at: .general) }

    @objc private func transcribeFile() { appModel.openRecordingPicker() }

    private func openWindow(at pane: SettingsPane) {
        guard lastState == .idle else { return }
        modelNotifications?.refreshPermission()
        panel?.close()
        if !appModel.windowCommandsBlocked { appModel.pane = pane }
        SettingsWindowController.shared.show(model: appModel)
    }

    private static let settingsShownKey = "SettingsShownOnFirstLaunch"

    /// Read the launch event now, before an asynchronous model load can lose
    /// the request or bring the window forward after the user has moved on.
    private func showWindowOnLaunch() {
        let event = NSAppleEventManager.shared().currentAppleEvent
        let reason = event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue
        let pid = event?.attributeDescriptor(forKeyword: keySenderPIDAttr)?.int32Value
        let sender = pid.flatMap { NSRunningApplication(processIdentifier: $0)?.bundleIdentifier }
        let first = !UserDefaults.standard.bool(forKey: Self.settingsShownKey)
        guard Self.shouldShowWindow(firstLaunch: first, reason: reason, sender: sender) else { return }
        UserDefaults.standard.set(true, forKey: Self.settingsShownKey)
        // Give the already queued model load a turn to publish its busy state.
        // The initial frame must not report a load failure during verification.
        DispatchQueue.main.async { [weak self] in
            guard let self, appModel.pane == .today else { return }
            openWindow(at: .today)
        }
    }

    static func shouldShowWindow(firstLaunch: Bool, reason: OSType?, sender: String?) -> Bool {
        guard reason != keyAELaunchedAsLogInItem, reason != keyAELaunchedAsServiceItem else { return false }
        return firstLaunch || sender == "com.apple.finder"
    }

    private func renderRadar() {
        modelNotifications?.update()
        defer { render(lastState) }
        guard let radar else { return }
        radarLine.title = radar.statusLine
        if let old = alertItem { menu.removeItem(old) }
        alertItem = radar.alertItem()
        if let item = alertItem {
            menu.insertItem(item, at: 0)
        }
    }

    private func renderModels() {
        guard let models else { return }
        modelsItem.submenu = models.buildMenu()
        if let active = models.activeModel, models.isLoaded(active) {
            let temporary = models.temporaryModel == nil ? "" : " (temporary)"
            modelLine.title = "Model: \(active.displayName)" + temporary
        } else if let active = models.activeModel {
            modelLine.title = "Model: \(active.displayName) not loaded. Pick it under Models to retry."
        } else if models.savedModelUnavailable {
            modelLine.title = "Saved model unavailable. Pick another in Models."
        } else {
            modelLine.title = "Model: not installed. Pick one under Models."
        }
    }

    /// Watch for changes without prompting. File transcription needs neither permission.
    private func startHotkeyWhenTrusted() {
        if AXIsProcessTrusted(), controller.startHotkey() {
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
        if menuItem.action == #selector(transcribeFile) { return appModel.canOpenFilePicker }
        if menuItem.action == #selector(openSettings) { return !appModel.windowCommandsBlocked }
        if menuItem.action == #selector(pasteLastTranscript) {
            return menuPasteTarget != nil && lastState == .idle && settings.keepHistory && !appModel.history.isEmpty
        }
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

    @objc private func pasteLastTranscript() {
        guard let target = menuPasteTarget, settings.keepHistory, let last = appModel.history.first else { return }
        Task { [weak self] in
            guard let self, settings.keepHistory, appModel.history.first?.id == last.id else { return }
            await controller.pasteAgain(last.text, target: target)
        }
    }

    @objc private func openAccessibility() {
        appModel.openAccessibilitySettings()
    }

    @objc private func openModelFolder() {
        let dir = ModelLocator.modelsDirectory
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        NSWorkspace.shared.open(dir)
    }
}
