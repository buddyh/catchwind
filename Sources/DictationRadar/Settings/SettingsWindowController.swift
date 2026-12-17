import AppKit
import SwiftUI

/// Opens the Settings window. CONTRACT: `show(model:)` is the only entry point
/// the rest of the app uses. The UI owner replaces this placeholder.
@MainActor
final class SettingsWindowController {
    static let shared = SettingsWindowController()

    func show(model: AppModel) {
        NSLog("DictationRadar: Settings window not built yet")
    }
}
