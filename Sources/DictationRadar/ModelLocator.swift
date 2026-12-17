import Foundation
import DictationCore

typealias DictationCoreState = DictationStateMachine.State

/// Where models live on disk. Phase 3 replaces the fixed default with the
/// verified model store; for now the app loads the default file if present.
enum ModelLocator {
    static let defaultModelFile = "cohere-transcribe-2.0-nano-Q8_0.gguf"

    static var supportDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Dictation Radar", isDirectory: true)
    }

    static var modelsDirectory: URL { supportDirectory.appendingPathComponent("Models", isDirectory: true) }

    static func activeModelURL() -> URL? {
        if let override = ProcessInfo.processInfo.environment["DICTATION_RADAR_MODEL"],
           FileManager.default.fileExists(atPath: override) {
            return URL(fileURLWithPath: override)
        }
        let url = modelsDirectory.appendingPathComponent(defaultModelFile)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }
}
