import Foundation
import DictationCore

typealias DictationCoreState = DictationStateMachine.State

/// Where the app keeps its files, and where it finds the runtime catalog.
enum ModelLocator {
    static let defaultModelID = "cohere-transcribe-2.0-nano"

    static var supportDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Dictation Radar", isDirectory: true)
    }

    static var modelsDirectory: URL { supportDirectory.appendingPathComponent("Models", isDirectory: true) }

    /// The catalog shipped inside the app bundle. During `swift run`, falls back
    /// to the repo copy next to the build products.
    static func loadCatalog() -> RuntimeCatalog? {
        var candidates: [URL] = []
        if let url = Bundle.main.url(forResource: "runtime-catalog", withExtension: "json") { candidates.append(url) }
        if let override = ProcessInfo.processInfo.environment["DICTATION_RADAR_CATALOG"] {
            candidates.append(URL(fileURLWithPath: override))
        }
        candidates.append(URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("data/runtime-catalog.json"))
        for url in candidates {
            if let data = try? Data(contentsOf: url), let catalog = try? RuntimeCatalog.decode(data) { return catalog }
        }
        return nil
    }
}
