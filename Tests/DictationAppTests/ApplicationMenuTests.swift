import AppKit
import Testing
@testable import DictationRadar

/// Uses real NSMenus and action dispatch in the test process. No windows, event
/// taps, downloads or file panels are opened and no user preferences are read.
@MainActor @Suite(.serialized)
struct ApplicationMenuTests {
    private func withMenu(_ test: (AppModel, ApplicationMenu) throws -> Void) rethrows {
        _ = NSApplication.shared
        let name = "Catchwind.Menu.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let model = AppModel(settings: SettingsStore(defaults: defaults))
        try test(model, ApplicationMenu(model: model))
    }

    @Test func nativeCommandsUseTheResponderChain() throws {
        try withMenu { _, menu in
            #expect(menu.main.items.compactMap { $0.submenu?.title } == [
                "Catchwind", "File", "Edit", "View", "Window", "Help"
            ])
            let commands = menu.main.items.flatMap { $0.submenu?.items ?? [] }
            for (key, action) in [
                "q": "terminate:", "w": "performClose:", "m": "performMiniaturize:",
                "h": "hide:", "z": "undo:", "x": "cut:", "c": "copy:", "v": "paste:", "a": "selectAll:"
            ] {
                let item = try #require(commands.first {
                    $0.keyEquivalent == key && $0.keyEquivalentModifierMask == .command
                })
                #expect(item.target == nil)
                #expect(item.action == NSSelectorFromString(action))
            }
            #expect(commands.first { $0.keyEquivalent == "," }?.title == "Settings…")
            #expect(commands.first { $0.keyEquivalent == "o" }?.title == "Transcribe File…")
            #expect(commands.contains { $0.title == "Import Model…" })
        }
    }

    @Test func firstRunAndFinderOpenAWindowButBackgroundLaunchesStayQuiet() {
        #expect(AppDelegate.shouldShowWindow(firstLaunch: true, reason: nil, sender: nil))
        #expect(AppDelegate.shouldShowWindow(firstLaunch: false, reason: nil, sender: "com.apple.finder"))
        #expect(!AppDelegate.shouldShowWindow(firstLaunch: false, reason: nil, sender: nil))
        for reason in [keyAELaunchedAsLogInItem, keyAELaunchedAsServiceItem] {
            #expect(!AppDelegate.shouldShowWindow(firstLaunch: true, reason: reason, sender: "com.apple.finder"))
        }
    }

    @Test func actualViewMenuActionsMatchTabsAndRefreshTheBoardOnce() throws {
        try withMenu { model, menu in
            var opened: [SettingsPane] = []
            var checks = 0
            model.open = { opened.append($0) }
            model.checkRadarNow = { checks += 1 }
            let view = try #require(menu.main.item(withTitle: "View")?.submenu)
            for (index, page) in SettingsPane.tabs.enumerated() {
                let item = try #require(view.item(withTitle: page.title))
                #expect(item.keyEquivalent == String(index + 1))
                #expect(menu.validateMenuItem(item))
                #expect(item.state == (page == .today ? .on : .off))
                view.performActionForItem(at: view.index(of: item))
            }
            #expect(opened == [.today, .radar, .models, .history, .vocabulary])
            let refresh = try #require(view.item(withTitle: "Refresh Leaderboard"))
            view.performActionForItem(at: view.index(of: refresh))
            #expect(opened.last == .radar && checks == 1)
            model.radarChecking = true
            #expect(!menu.validateMenuItem(refresh))
            view.performActionForItem(at: view.index(of: refresh))
            #expect(checks == 1)
        }
    }

    @Test func fileCommandsRespectRunningWorkAndProtectSheets() throws {
        try withMenu { model, menu in
            var opened: [SettingsPane] = []
            model.open = { opened.append($0) }
            let file = try #require(menu.main.item(withTitle: "File")?.submenu)
            let transcribe = try #require(file.item(withTitle: "Transcribe File…"))
            let load = try #require(file.item(withTitle: "Import Model…"))
            model.dictation = .handsFree
            #expect(!menu.validateMenuItem(transcribe) && !menu.validateMenuItem(load))
            file.performActionForItem(at: file.index(of: transcribe))
            #expect(opened.isEmpty)
            model.dictation = .ready
            model.voiceRecordingPrompt = 1
            #expect(!model.canOpenFilePicker)
            model.voiceRecordingPrompt = nil
            model.importInProgress = true
            #expect(!model.canOpenFilePicker)
            model.importInProgress = false
            model.canChangeModel = false
            #expect(!model.canOpenFilePicker)
            model.canChangeModel = true
            #expect(menu.validateMenuItem(transcribe) && menu.validateMenuItem(load))
            // No model is installed in the fixture. Cmd-O must route to the
            // existing first-run explanation before asking for a recording.
            file.performActionForItem(at: file.index(of: transcribe))
            #expect(opened == [.today] && model.fileProblem != nil)
            #expect(!menu.validateMenuItem(transcribe) && !menu.validateMenuItem(load))
        }
    }

    @Test func updateCommandOnlyAppearsInUpdateEnabledBuilds() throws {
        try withMenu { model, local in
            let update = NSMenuItem(title: "Check for App Updates…", action: nil, keyEquivalent: "")
            let release = ApplicationMenu(model: model, updateItem: update)
            let app = try #require(local.main.items.first?.submenu)
            #expect(app.item(withTitle: update.title) == nil)
            #expect(release.main.items.first?.submenu?.item(withTitle: update.title) === update)
            #expect(AboutPane.versionLabel(version: "0.2.0", build: "2") == "Version 0.2.0 (build 2)")
            #expect(AboutPane.sourceRef(version: "dev") == "main")
            #expect(AboutPane.sourceRef(version: "0.3.2") == "v0.3.2")
            #expect(AboutPane.versionLabel(version: "dev", build: nil) == "Version dev")
        }
    }
}
