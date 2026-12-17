import AppKit
import SwiftUI

/// Opens the Settings window. CONTRACT: `show(model:)` is the only entry point
/// the rest of the app uses.
///
/// The app runs as an accessory (no Dock icon), so `show` activates the app
/// itself. There is one window; closing it hides it, and its position is saved.
@MainActor
final class SettingsWindowController {
    static let shared = SettingsWindowController()

    private var window: NSWindow?
    private weak var model: AppModel?
    private var activeObserver: NSObjectProtocol?
    private var closeObserver: NSObjectProtocol?

    func show(model: AppModel) {
        let window = self.window ?? makeWindow(model: model)
        if self.model !== model {
            window.contentViewController = Self.hosting(model)
            self.model = model
        }
        model.refresh()
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    private func makeWindow(model: AppModel) -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 720, height: 600),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: true
        )
        window.title = "Catchwind Settings"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        // An empty unified toolbar makes the tall title bar band that the
        // sidebar and the pane title sit in, as in System Settings.
        let toolbar = NSToolbar(identifier: "SettingsToolbar")
        toolbar.showsBaselineSeparator = false
        window.toolbar = toolbar
        window.toolbarStyle = .unified
        window.isReleasedWhenClosed = false
        window.collectionBehavior.insert(.moveToActiveSpace)
        window.contentMinSize = NSSize(width: 680, height: 480)
        window.contentViewController = Self.hosting(model)
        window.setContentSize(NSSize(width: 720, height: 600))
        if !window.setFrameUsingName("DictationRadarSettings") {
            window.center()
        }
        window.setFrameAutosaveName("DictationRadarSettings")

        activeObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.window?.isVisible == true else { return }
                self.model?.refresh()
            }
        }

        // Closing the window ends a voice recording, so the mic never stays on unseen.
        closeObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: window, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let model = self?.model, model.voiceRecordingPrompt != nil else { return }
                model.stopVoiceRecording()
            }
        }

        self.window = window
        self.model = model
        return window
    }

    /// The SwiftUI root. It sets only the minimum size, so the window keeps
    /// the size the user gave it.
    private static func hosting(_ model: AppModel) -> NSHostingController<SettingsView> {
        let controller = NSHostingController(rootView: SettingsView(model: model))
        controller.sizingOptions = [.minSize]
        return controller
    }
}
