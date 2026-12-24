import Foundation

/// Carries over what the app saved under its first name, Dictation Radar.
/// Only the app itself moves anything, once, when it starts. The commands never do.
public enum LegacyMigration {
    public static let bundleID = "com.buddyh.catchwind"
    public static let legacyBundleID = "com.buddyh.dictation-radar"

    /// Set once the old settings were looked at. True when there were any.
    static let doneKey = "MigratedFromDictationRadar"

    /// Copy every old setting that has no new value yet. The old ones stay.
    /// Runs once, so a setting the user resets later doesn't come back.
    public static func copySettings(from legacyDomain: String = legacyBundleID, to domain: String = bundleID,
                                    in defaults: UserDefaults) {
        // Read the domains, not `defaults`, which also has values from macOS.
        let current = defaults.persistentDomain(forName: domain) ?? [:]
        guard current[doneKey] == nil else { return }
        let legacy = defaults.persistentDomain(forName: legacyDomain) ?? [:]
        for (key, value) in legacy where current[key] == nil { defaults.set(value, forKey: key) }
        defaults.set(!legacy.isEmpty, forKey: doneKey) // last, so an interrupted copy starts again
    }

    /// True when this user had the app under its old ID, so macOS asks for the permissions again.
    public static func cameFromLegacyApp(_ defaults: UserDefaults) -> Bool { defaults.bool(forKey: doneKey) }
}

/// The app's folder in Application Support, under its new or its old name.
public struct SupportFolder: Sendable {
    public enum MoveResult: Equatable, Sendable {
        case nothingToMove
        case moved
        /// Neither folder was touched. The new one is in use.
        case bothPresent
        /// The old folder was not touched. It stays in use, and the next launch tries again.
        case failed(String)
    }

    public let current: URL
    public let legacy: URL

    /// `parent` is Application Support, or another folder in tests.
    public init(parent: URL) {
        current = parent.appendingPathComponent("Catchwind", isDirectory: true)
        legacy = parent.appendingPathComponent("Dictation Radar", isDirectory: true)
    }

    /// The folder to read and write. It is the old one until the app has moved it: a new
    /// folder made beside it, for example by a command, would keep the move from happening.
    public var inUse: URL {
        !Self.isFolder(current) && Self.isFolder(legacy) ? legacy : current
    }

    /// Give the old folder its new name. It is renamed, never copied: a copied model
    /// has another inode, and would count as not installed (see `VerifiedFile`).
    public func moveLegacy() -> MoveResult {
        guard Self.isFolder(legacy) else { return .nothingToMove }
        guard !Self.isFolder(current) else { return .bothPresent }
        // Unlike FileManager, this never copies to another disk and never replaces anything.
        guard renamex_np(legacy.path, current.path, UInt32(RENAME_EXCL)) == 0 else {
            return .failed(String(cString: strerror(errno)))
        }
        makePrivate()
        return .moved
    }

    /// Only the user may open the folders or read the history. Links are left alone,
    /// because they can lead to files outside the folder.
    private func makePrivate() {
        let files = FileManager.default
        func set(_ mode: Int, _ url: URL) {
            try? files.setAttributes([.posixPermissions: mode], ofItemAtPath: url.path)
        }
        set(0o700, current)
        let contents = files.enumerator(at: current, includingPropertiesForKeys: [.isDirectoryKey])
        while let url = contents?.nextObject() as? URL {
            if (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true { set(0o700, url) }
        }
        let history = current.appendingPathComponent("history.json")
        if (try? files.attributesOfItem(atPath: history.path))?[.type] as? FileAttributeType == .typeRegular {
            set(0o600, history)
        }
    }

    private static func isFolder(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && isDirectory.boolValue
    }
}
