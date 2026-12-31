import Foundation
import DictationCore

typealias DictationCoreState = DictationStateMachine.State

/// Where the app keeps its files, and where it finds the runtime catalog.
enum ModelLocator {
    static let defaultModelID = "cohere-transcribe-2.0-nano"

    static var supportFolder: SupportFolder {
        SupportFolder(parent: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0])
    }

    static var supportDirectory: URL { supportFolder.inUse }

    static var modelsDirectory: URL { supportDirectory.appendingPathComponent("Models", isDirectory: true) }

    /// The user's voice recordings for Download and Test. Private to the user.
    static var voiceDirectory: URL { supportDirectory.appendingPathComponent("Voice", isDirectory: true) }

    /// The user's own words. `CATCHWIND_VOCABULARY` points to another file, for tests.
    static var vocabularyFile: VocabularyFile {
        if let path = ProcessInfo.processInfo.environment["CATCHWIND_VOCABULARY"] {
            return VocabularyFile(url: URL(fileURLWithPath: path))
        }
        return VocabularyFile(url: supportDirectory.appendingPathComponent("vocabulary.txt"))
    }

    static func loadCatalog() -> RuntimeCatalog? {
        guard let bundled = loadBundledCatalog() else { return nil }
        return CatalogFeed.live.cached(for: bundled)?.applying(to: bundled) ?? bundled.availableOnThisMac()
    }

    /// Retain all package templates for validation before filtering for this Mac.
    static func loadBundledCatalog() -> RuntimeCatalog? {
        var candidates: [URL] = []
        if Bundle.main.bundleURL.pathExtension != "app",
           let override = ProcessInfo.processInfo.environment["DICTATION_RADAR_CATALOG"] {
            candidates.append(URL(fileURLWithPath: override))
        }
        if let url = Bundle.main.url(forResource: "runtime-catalog", withExtension: "json") {
            candidates.append(url)
        } else if Bundle.main.bundleURL.pathExtension != "app" {
            // Not running from an app bundle (`swift run`): use the repo copy.
            candidates.append(URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("data/runtime-catalog.json"))
        }
        for url in candidates {
            if let data = try? Data(contentsOf: url), let catalog = try? RuntimeCatalog.decode(data) {
                return catalog
            }
        }
        return nil
    }

    private static var commandLink: URL { supportDirectory.appendingPathComponent("catchwind") }

    /// The command to give an agent: the link when it works, or else this copy of the app.
    static var commandPath: String {
        let link = commandLink.path
        return FileManager.default.isExecutableFile(atPath: link) ? link : Bundle.main.executablePath ?? link
    }

    /// Leave a link to this copy of the app beside the vocabulary, so a coding agent
    /// can find the `vocab` command wherever the app is, even from a sandbox.
    static func linkCommand() {
        // Not for `swift run`, or for a copy that macOS runs from a temporary folder: those paths go away.
        guard let executable = Bundle.main.executablePath, Bundle.main.bundleURL.pathExtension == "app",
              !executable.contains("/AppTranslocation/") else { return }
        let link = commandLink.path
        let files = FileManager.default
        if (try? files.destinationOfSymbolicLink(atPath: link)) == executable { return }
        do {
            try files.createDirectory(at: supportDirectory, withIntermediateDirectories: true)
            // Only ever replace a link, never a file of the user's.
            if (try? files.destinationOfSymbolicLink(atPath: link)) != nil { try files.removeItem(atPath: link) }
            try files.createSymbolicLink(atPath: link, withDestinationPath: executable)
        } catch {
            NSLog("DictationRadar command link: %@", String(describing: error))
        }
    }
}
