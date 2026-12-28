import AppKit
import UniformTypeIdentifiers

/// The full window has its own menu bar. Standard editing and window actions
/// go through the responder chain so they also work in text fields and sheets.
@MainActor
final class ApplicationMenu: NSObject, NSMenuItemValidation {
    let main = NSMenu()
    private let services = NSMenu(title: "Services")
    private let window = NSMenu(title: "Window")
    private let help = NSMenu(title: "Help")
    private let model: AppModel

    init(model: AppModel, updateItem: NSMenuItem? = nil) {
        self.model = model
        super.init()

        let app = NSMenu(title: "Catchwind")
        pane(.about, in: app, title: "About Catchwind")
        if let updateItem { app.addItem(updateItem) }
        app.addItem(.separator())
        pane(.general, in: app, title: "Settings…", key: ",")
        app.addItem(.separator())
        app.addItem(withTitle: services.title, action: nil, keyEquivalent: "").submenu = services
        app.addItem(.separator())
        app.addItem(withTitle: "Hide Catchwind", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(withTitle: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)),
                    keyEquivalent: "h").keyEquivalentModifierMask = [.command, .option]
        app.addItem(withTitle: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        app.addItem(.separator())
        app.addItem(withTitle: "Quit Catchwind", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        let file = NSMenu(title: "File")
        file.addItem(withTitle: "Transcribe File…", action: #selector(transcribe), keyEquivalent: "o").target = self
        file.addItem(withTitle: "Import Model…", action: #selector(importModel), keyEquivalent: "I").target = self
        file.addItem(withTitle: "Show Model Folder", action: #selector(showFolder), keyEquivalent: "").target = self
        file.addItem(.separator())
        file.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")

        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Paste and Match Style", action: #selector(NSTextView.pasteAsPlainText(_:)),
                     keyEquivalent: "v").keyEquivalentModifierMask = [.command, .option, .shift]
        edit.addItem(withTitle: "Delete", action: #selector(NSText.delete(_:)), keyEquivalent: "")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")

        let view = NSMenu(title: "View")
        for (index, page) in SettingsPane.tabs.enumerated() {
            pane(page, in: view, title: page.title, key: String(index + 1))
        }
        view.addItem(.separator())
        view.addItem(withTitle: "Refresh Leaderboard", action: #selector(refresh), keyEquivalent: "r").target = self
        view.addItem(.separator())
        view.addItem(withTitle: "Enter Full Screen", action: #selector(NSWindow.toggleFullScreen(_:)),
                     keyEquivalent: "f").keyEquivalentModifierMask = [.control, .command]

        window.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        window.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        window.addItem(.separator())
        window.addItem(withTitle: "Bring All to Front", action: #selector(NSApplication.arrangeInFront(_:)), keyEquivalent: "")

        help.addItem(withTitle: "Catchwind Help", action: #selector(openHelp), keyEquivalent: "?").target = self
        pane(.permissions, in: help, title: "Review Permissions")

        for menu in [app, file, edit, view, window, help] {
            main.addItem(withTitle: menu.title, action: nil, keyEquivalent: "").submenu = menu
        }
    }

    func install(on app: NSApplication) {
        app.mainMenu = main
        app.servicesMenu = services
        app.windowsMenu = window
        app.helpMenu = help
    }

    private func pane(_ page: SettingsPane, in menu: NSMenu, title: String, key: String = "") {
        let item = menu.addItem(withTitle: title, action: #selector(showPane(_:)), keyEquivalent: key)
        item.target = self
        item.representedObject = page
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if let page = item.representedObject as? SettingsPane, SettingsPane.tabs.contains(page) {
            item.state = model.pane == page ? .on : .off
        }
        guard !model.windowCommandsBlocked else { return false }
        switch item.action {
        case #selector(transcribe), #selector(importModel): return model.canOpenFilePicker
        case #selector(refresh): return !model.radarChecking && !model.catalogMissing
        case #selector(showFolder): return !model.catalogMissing
        default: return true
        }
    }

    @objc private func showPane(_ sender: NSMenuItem) {
        guard !model.windowCommandsBlocked, let page = sender.representedObject as? SettingsPane else { return }
        model.open(page)
    }

    @objc private func transcribe() { model.openRecordingPicker() }

    @objc private func importModel() {
        guard model.canOpenFilePicker else { return }
        model.open(.models)
        model.chooseModelFile()
    }

    @objc private func showFolder() { model.showModelFolder() }

    @objc private func refresh() {
        guard !model.windowCommandsBlocked, !model.radarChecking else { return }
        model.open(.radar)
        model.checkRadarNow()
    }

    @objc private func openHelp() {
        NSWorkspace.shared.open(URL(string: "https://github.com/buddyh/catchwind#readme")!)
    }
}

extension AppModel {
    /// Don't change the target of a live dictation or navigate underneath a sheet.
    var windowCommandsBlocked: Bool {
        dictation != .ready || voiceRecordingPrompt != nil || shortcutRecording.isRecording ||
            fileTranscript != nil || fileProblem != nil || comparison != nil || fixing != nil ||
            NSApp?.modalWindow != nil || SettingsWindowController.shared.hasSheet
    }

    var canOpenFilePicker: Bool {
        !windowCommandsBlocked && !catalogMissing && canChangeModel && !importInProgress && !comparing
    }

    func openRecordingPicker() {
        guard canOpenFilePicker else { return }
        open(.today)
        chooseRecording()
    }

    /// Shared by File > Import Model and the Models page.
    func chooseModelFile() {
        guard canOpenFilePicker else { return }
        let panel = NSOpenPanel()
        panel.prompt = "Import"
        panel.message = "Choose a speech model you trust. Catchwind will test a local copy with a short English clip."
        panel.allowedContentTypes = [UTType(filenameExtension: "gguf") ?? .data]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url { importModel(url) }
    }
}
