import AppKit
import SwiftUI

/// Opens the app's window. CONTRACT: `show(model:)` is the only entry point
/// the rest of the app uses.
///
/// The full window owns the Dock icon and app menus. Closing it leaves the
/// menu bar utility running. Neither the recording pill nor the popover promotes it.
@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    static let shared = SettingsWindowController()

    private var window: NSWindow?
    private weak var model: AppModel?
    private var activeObserver: NSObjectProtocol?
    var hasSheet: Bool { window?.attachedSheet != nil }

    func show(model: AppModel) {
        if NSApp.activationPolicy() != .regular {
            NSApp.setActivationPolicy(.regular)
        }
        let window = self.window ?? makeWindow(model: model)
        if self.model !== model {
            window.contentViewController = Self.hosting(model)
            self.model = model
        }
        model.refresh()
        if NSApp.isHidden { NSApp.unhide(nil) }
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    private func makeWindow(model: AppModel) -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 760, height: 620),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: true
        )
        window.title = "Catchwind"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.collectionBehavior.insert(.moveToActiveSpace)
        window.contentMinSize = NSSize(width: 680, height: 480)
        window.contentViewController = Self.hosting(model)
        window.setContentSize(NSSize(width: 760, height: 620))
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

        NotificationCenter.default.addObserver(self, selector: #selector(endWindowRecording),
            name: NSApplication.willHideNotification, object: NSApp)

        self.window = window
        self.model = model
        return window
    }

    // Don't let a shortcut capture or sample recording continue out of sight.
    @objc private func endWindowRecording() {
        model?.shortcutRecording.cancel()
        if model?.voiceRecordingPrompt != nil { model?.stopVoiceRecording() }
    }

    func windowWillMiniaturize(_ notification: Notification) { endWindowRecording() }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        !hasSheet && model?.fileTranscript == nil
    }

    func windowWillClose(_ notification: Notification) {
        endWindowRecording()
        // AppKit sends willClose while the window is still visible. A quick
        // reopen must cancel the demotion, including when it was minimized.
        DispatchQueue.main.async { [weak self] in
            guard let window = self?.window, !window.isVisible, !window.isMiniaturized else { return }
            NSApp.setActivationPolicy(.accessory)
        }
    }

    /// The SwiftUI root. It sets only the minimum size, so the window keeps
    /// the size the user gave it.
    private static func hosting(_ model: AppModel) -> NSHostingController<SettingsView> {
        let controller = NSHostingController(rootView: SettingsView(model: model))
        controller.sizingOptions = [.minSize]
        return controller
    }
}
