import AppKit
import DictationCore

/// Moves what the app saved as Dictation Radar, before anything reads it.
/// Call it only where the app starts, never from a command.
@MainActor
enum LegacyUpgrade {
    static func runAtLaunch() {
        // Not for `swift run` or a fork: their settings are not the app's.
        guard Bundle.main.bundleIdentifier == LegacyMigration.bundleID else { return }
        waitForOldCopyToQuit()
        LegacyMigration.copySettings(in: .standard)
        let folder = ModelLocator.supportFolder
        switch folder.moveLegacy() {
        case .nothingToMove: break
        case .moved: NSLog("DictationRadar migration: moved the support folder to %@", folder.current.path)
        case .bothPresent: NSLog("DictationRadar migration: both folders exist, leaving the old one at %@", folder.legacy.path)
        case let .failed(reason): NSLog("DictationRadar migration: still using %@: %@", folder.legacy.path, reason)
        }
    }

    /// macOS lets a copy with the old ID run beside this one. It would write its history to
    /// the old path again after the move, and both would listen for the dictation key.
    private static func waitForOldCopyToQuit() {
        while NSRunningApplication.runningApplications(withBundleIdentifier: LegacyMigration.legacyBundleID)
            .contains(where: { !$0.isTerminated }) {
            let alert = NSAlert()
            alert.messageText = "An older copy of Catchwind is open"
            alert.informativeText = "Quit it from its menu bar icon first. Your models, settings and history then move to this version."
            alert.addButton(withTitle: "Try Again")
            alert.addButton(withTitle: "Quit")
            NSApp.activate()
            guard alert.runModal() == .alertFirstButtonReturn else { exit(0) }
        }
    }
}
