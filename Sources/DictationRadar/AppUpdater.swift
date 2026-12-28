import AppKit
import DictationCore
import Sparkle

/// Checks for app updates with Sparkle. Only release builds have one, see `UpdatePolicy`.
@MainActor
final class AppUpdater: NSObject {
    let menuItem = NSMenuItem(title: AppUpdater.menuTitle, action: nil, keyEquivalent: "")
    let applicationItem = NSMenuItem(title: AppUpdater.menuTitle, action: nil, keyEquivalent: "")
    private static let menuTitle = "Check for App Updates…"

    private var controller: SPUStandardUpdaterController!
    private var automaticChecksObservation: NSKeyValueObservation?
    private let gate = RelaunchGate()
    private var showWaiting: (String?) -> Void = { _ in }
    /// True from the moment Sparkle starts to replace the app.
    private var isRelaunching = false

    /// Nil when this build has no public signing key. Sparkle never starts then.
    init?(bundle: Bundle = .main) {
        guard UpdatePolicy.isEnabled(publicKey: bundle.object(forInfoDictionaryKey: "SUPublicEDKey") as? String) else {
            return nil
        }
        super.init()
        controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: self, userDriverDelegate: self)
        // Sparkle's controller also enables and disables the item.
        for item in [menuItem, applicationItem] {
            item.target = controller
            item.action = #selector(SPUStandardUpdaterController.checkForUpdates(_:))
        }
        controller.startUpdater()
    }

    /// Show the automatic check setting in Settings > About. Sparkle stores it
    /// and can change it too, when it asks the user on the second launch.
    func bind(to model: AppModel) {
        model.updatesSupported = true
        model.filePresenceChanged = { [weak self] in self?.gate.fileChanged(isOpen: $0) }
        gate.fileChanged(isOpen: model.fileTranscript != nil)
        model.comparisonActivityChanged = { [weak self] in self?.gate.comparisonChanged(isRunning: $0) }
        gate.comparisonChanged(isRunning: model.comparisonTask != nil)
        showWaiting = { [weak model] in model?.waitingUpdate = $0 }
        model.checkForUpdates = { [weak self] in self?.controller.checkForUpdates(nil) }
        model.setAutomaticUpdateChecks = { [weak self] in
            self?.controller.updater.automaticallyChecksForUpdates = $0
        }
        automaticChecksObservation = controller.updater.observe(
            \.automaticallyChecksForUpdates, options: [.initial, .new]
        ) { [weak model] updater, _ in
            MainActor.assumeIsolated { model?.automaticUpdateChecks = updater.automaticallyChecksForUpdates }
        }
    }

    func dictationChanged(isDictating: Bool) {
        gate.dictationChanged(isDictating: isDictating)
    }

    /// Sparkle asks only once whether to wait. If the user starts to dictate
    /// again just before macOS asks the app to quit, make the quit wait too.
    func terminateReply() -> NSApplication.TerminateReply {
        guard isRelaunching else { return .terminateNow }
        return gate.hold { NSApp.reply(toApplicationShouldTerminate: true) } ? .terminateLater : .terminateNow
    }
}

extension AppUpdater: SPUUpdaterDelegate {
    func updater(_ updater: SPUUpdater, shouldPostponeRelaunchForUpdate item: SUAppcastItem,
                 untilInvokingBlock installHandler: @escaping () -> Void) -> Bool {
        gate.hold(installHandler)
    }

    func updaterWillRelaunchApplication(_ updater: SPUUpdater) {
        isRelaunching = true
    }

    func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: (any Error)?) {
        isRelaunching = false
    }
}

/// The app often runs in the menu bar alone. Keep scheduled updates behind
/// other windows and show a waiting update in both menus.
extension AppUpdater: @preconcurrency SPUStandardUserDriverDelegate {
    var supportsGentleScheduledUpdateReminders: Bool { true }

    /// Never take the focus away from the text field the user dictates into.
    func standardUserDriverShouldHandleShowingScheduledUpdate(_ update: SUAppcastItem,
                                                              andInImmediateFocus immediateFocus: Bool) -> Bool {
        !(immediateFocus && gate.isDictating)
    }

    func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem,
                                                   state: SPUUserUpdateState) {
        guard !state.userInitiated else { return }
        menuItem.title = "Update to \(update.displayVersionString)…"
        applicationItem.title = menuItem.title
        showWaiting(update.displayVersionString)
    }

    func standardUserDriverWillFinishUpdateSession() {
        menuItem.title = Self.menuTitle
        applicationItem.title = Self.menuTitle
        showWaiting(nil)
    }
}
