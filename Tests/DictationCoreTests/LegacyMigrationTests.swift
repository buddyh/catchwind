import Foundation
import Testing
@testable import DictationCore

@Suite struct SupportFolderTests {
    private let files = FileManager.default

    /// A temporary stand-in for Application Support.
    private func withParent(_ body: (URL, SupportFolder) throws -> Void) throws {
        let parent = files.temporaryDirectory.appendingPathComponent("SupportFolderTests-\(UUID().uuidString)")
        try files.createDirectory(at: parent, withIntermediateDirectories: true)
        defer {
            try? files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: parent.path)
            try? files.removeItem(at: parent)
        }
        try body(parent, SupportFolder(parent: parent))
    }

    /// What an old install has on disk, with the modes it has there.
    private func fillLegacy(_ folder: SupportFolder) throws {
        for name in ["Models", "Radar", "Voice"] {
            try files.createDirectory(at: folder.legacy.appendingPathComponent(name), withIntermediateDirectories: true,
                                      attributes: [.posixPermissions: 0o755])
        }
        for (name, mode) in [("Models/model.gguf", 0o644), ("Models/selection.json", 0o644), ("Radar/v1.json", 0o644),
                             ("Radar/v1.etag", 0o644), ("Radar/alerts.json", 0o644), ("Voice/samples.json", 0o600),
                             ("vocabulary.txt", 0o600), (".vocabulary.txt.lock", 0o600), ("history.json", 0o644)] {
            #expect(files.createFile(atPath: folder.legacy.appendingPathComponent(name).path, contents: Data(name.utf8),
                                     attributes: [.posixPermissions: mode]))
        }
        try files.createSymbolicLink(atPath: folder.legacy.appendingPathComponent("catchwind").path,
                                     withDestinationPath: "/nowhere/DictationRadar")
    }

    private func mode(_ url: URL) throws -> Int? {
        try files.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
    }

    @Test func upgradeMovesEverythingAndKeepsModelsVerified() throws {
        try withParent { _, folder in
            try fillLegacy(folder)
            let names = try files.subpathsOfDirectory(atPath: folder.legacy.path).sorted()
            let model = VerifiedFile.current(at: folder.legacy.appendingPathComponent("Models/model.gguf"), sha256: "x")
            #expect(model != nil)
            #expect(folder.inUse == folder.legacy)

            #expect(folder.moveLegacy() == .moved)

            #expect(folder.inUse == folder.current)
            #expect(!files.fileExists(atPath: folder.legacy.path))
            #expect(try files.subpathsOfDirectory(atPath: folder.current.path).sorted() == names)
            // Same size, date and inode, so nothing is hashed or downloaded again.
            #expect(VerifiedFile.current(at: folder.current.appendingPathComponent("Models/model.gguf"), sha256: "x") == model)
        }
    }

    @Test func movedFolderIsPrivate() throws {
        try withParent { _, folder in
            try fillLegacy(folder)
            #expect(folder.moveLegacy() == .moved)
            #expect(try mode(folder.current) == 0o700)
            for name in ["Models", "Radar", "Voice"] {
                #expect(try mode(folder.current.appendingPathComponent(name)) == 0o700)
            }
            for name in ["history.json", "vocabulary.txt", "Voice/samples.json"] {
                #expect(try mode(folder.current.appendingPathComponent(name)) == 0o600)
            }
        }
    }

    @Test func linkedFilesAndFoldersOutsideKeepTheirPermissions() throws {
        try withParent { parent, folder in
            try files.createDirectory(at: folder.legacy, withIntermediateDirectories: true)
            let disk = parent.appendingPathComponent("disk"), file = parent.appendingPathComponent("file")
            try files.createDirectory(at: disk, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o755])
            #expect(files.createFile(atPath: file.path, contents: nil, attributes: [.posixPermissions: 0o644]))
            try files.createSymbolicLink(at: folder.legacy.appendingPathComponent("Models"), withDestinationURL: disk)
            try files.createSymbolicLink(at: folder.legacy.appendingPathComponent("history.json"), withDestinationURL: file)
            #expect(folder.moveLegacy() == .moved)
            #expect(try mode(disk) == 0o755)
            #expect(try mode(file) == 0o644)
        }
    }

    @Test func bothPresentTouchesNeitherAndUsesTheNewOne() throws {
        try withParent { _, folder in
            try fillLegacy(folder)
            try files.createDirectory(at: folder.current, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o755])
            let names = try files.subpathsOfDirectory(atPath: folder.legacy.path).sorted()
            #expect(folder.moveLegacy() == .bothPresent)
            #expect(folder.inUse == folder.current)
            #expect(try files.subpathsOfDirectory(atPath: folder.legacy.path).sorted() == names)
            #expect(try files.contentsOfDirectory(atPath: folder.current.path) == [])
            #expect(try mode(folder.current) == 0o755)
            #expect(try mode(folder.legacy.appendingPathComponent("Models")) == 0o755)
        }
    }

    @Test func cleanInstallCreatesNothing() throws {
        try withParent { parent, folder in
            #expect(folder.inUse == folder.current)
            #expect(folder.moveLegacy() == .nothingToMove)
            let created = try files.contentsOfDirectory(atPath: parent.path)
            #expect(created.isEmpty)
        }
    }

    @Test func secondLaunchDoesNothing() throws {
        try withParent { _, folder in
            try fillLegacy(folder)
            #expect(folder.moveLegacy() == .moved)
            try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.current.path)
            #expect(folder.moveLegacy() == .nothingToMove)
            #expect(try mode(folder.current) == 0o755)
        }
    }

    @Test func failedMoveKeepsUsingTheOldFolder() throws {
        try withParent { parent, folder in
            try fillLegacy(folder)
            let names = try files.subpathsOfDirectory(atPath: folder.legacy.path).sorted()
            try files.setAttributes([.posixPermissions: 0o500], ofItemAtPath: parent.path)
            #expect(folder.moveLegacy() == .failed("Permission denied"))
            #expect(folder.inUse == folder.legacy)
            #expect(try files.subpathsOfDirectory(atPath: folder.legacy.path).sorted() == names)
            // The next launch tries again.
            try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: parent.path)
            #expect(folder.moveLegacy() == .moved)
        }
    }

    @Test func moveNeverReplacesAFileWithTheNewName() throws {
        try withParent { _, folder in
            try fillLegacy(folder)
            #expect(files.createFile(atPath: folder.current.path, contents: Data("mine".utf8)))
            #expect(folder.moveLegacy() == .failed("File exists"))
            #expect(folder.inUse == folder.legacy)
            #expect(files.contents(atPath: folder.current.path) == Data("mine".utf8))
        }
    }

    /// A `vocab` command before the first launch: it edits the old file, and the move still works after.
    @Test func commandBeforeTheMoveUsesTheOldFolder() throws {
        try withParent { _, folder in
            try files.createDirectory(at: folder.legacy, withIntermediateDirectories: true)
            try Data("Riley: rylee\n".utf8).write(to: folder.legacy.appendingPathComponent("vocabulary.txt"))
            let file = VocabularyFile(url: folder.inUse.appendingPathComponent("vocabulary.txt"))
            #expect(try file.text() == "Riley: rylee\n")
            try file.add("QuickTime", heard: ["quick time"])
            #expect(!files.fileExists(atPath: folder.current.path))

            #expect(folder.moveLegacy() == .moved)
            let moved = VocabularyFile(url: folder.inUse.appendingPathComponent("vocabulary.txt"))
            #expect(try moved.text().contains("QuickTime: quick time"))
            #expect(try moved.text().contains("Riley: rylee"))
        }
    }
}

@Suite(.serialized) struct LegacySettingsTests {
    /// Two throwaway domains: the old one and the new one. Their names are fixed, because
    /// macOS keeps an empty file for each domain that was ever used.
    private func withDomains(_ body: (_ legacy: String, _ domain: String, _ defaults: UserDefaults) -> Void) {
        let legacy = "LegacySettingsTests.old", domain = "LegacySettingsTests.new"
        let defaults = UserDefaults(suiteName: domain)!
        func clear() { for name in [legacy, domain] { defaults.removePersistentDomain(forName: name) } }
        clear() // a run that was stopped may have left something
        body(legacy, domain, defaults)
        clear()
    }

    private let old: [String: Any] = [
        "Hotkey": "rightCommand", "HotkeyMode": "hold", "RadarSizeLimit": "unlimited", "KeepHistory": false,
        "SettingsShownOnFirstLaunch": true, "NSWindow Frame DictationRadarSettings": "840 428 688 1238 0 0 4224 1752 ",
        "SUEnableAutomaticChecks": true, "ASettingAddedLater": 3,
    ]

    @Test func upgradeCopiesEverySettingAndKeepsTheOldOnes() {
        withDomains { legacy, domain, defaults in
            defaults.setPersistentDomain(old, forName: legacy)
            LegacyMigration.copySettings(from: legacy, to: domain, in: defaults)
            var copied = defaults.persistentDomain(forName: domain) ?? [:]
            #expect(copied.removeValue(forKey: LegacyMigration.doneKey) as? Bool == true)
            #expect(copied as NSDictionary == old as NSDictionary)
            #expect((defaults.persistentDomain(forName: legacy) ?? [:]) as NSDictionary == old as NSDictionary)
            #expect(LegacyMigration.cameFromLegacyApp(defaults))
            #expect(HotkeyPreference(defaults: defaults).hotkey == .preset(.rightCommand))
        }
    }

    @Test func newValuesWin() {
        withDomains { legacy, domain, defaults in
            defaults.setPersistentDomain(old, forName: legacy)
            defaults.set("fn", forKey: "Hotkey")
            LegacyMigration.copySettings(from: legacy, to: domain, in: defaults)
            #expect(defaults.string(forKey: "Hotkey") == "fn")
            #expect(defaults.string(forKey: "HotkeyMode") == "hold")
        }
    }

    @Test func secondLaunchCopiesNothing() {
        withDomains { legacy, domain, defaults in
            defaults.setPersistentDomain(old, forName: legacy)
            LegacyMigration.copySettings(from: legacy, to: domain, in: defaults)
            defaults.removeObject(forKey: "Hotkey") // the user reset it
            LegacyMigration.copySettings(from: legacy, to: domain, in: defaults)
            #expect(defaults.string(forKey: "Hotkey") == nil)
            #expect(LegacyMigration.cameFromLegacyApp(defaults))
        }
    }

    @Test func cleanInstallIsNotAnUpgrade() {
        withDomains { legacy, domain, defaults in
            LegacyMigration.copySettings(from: legacy, to: domain, in: defaults)
            #expect(!LegacyMigration.cameFromLegacyApp(defaults))
            #expect(defaults.persistentDomain(forName: domain)?.keys.sorted() == [LegacyMigration.doneKey])
        }
    }

    /// The move only runs in an app with this ID, so the two must not drift apart.
    @Test func infoPlistHasTheNewBundleID() throws {
        let plist = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Resources/Info.plist")
        let info = try PropertyListSerialization.propertyList(from: Data(contentsOf: plist), format: nil) as? [String: Any]
        #expect(info?["CFBundleIdentifier"] as? String == LegacyMigration.bundleID)
    }
}
