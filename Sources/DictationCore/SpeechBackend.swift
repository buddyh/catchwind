import Foundation

/// Catchwind picks the engine for each reviewed artifact. A filename alone
/// never makes an import eligible for download, a score or an alert.
public enum SpeechBackend: String, Sendable {
    case transcribe = "gguf"
    case phonon
    case sherpa
    case mlx

    /// Use the helper from this app, never from a model, PATH or the current directory.
    public static let mlxHelper: URL? = {
        let contents: URL
        if Bundle.main.bundleURL.pathExtension == "app" {
            contents = Bundle.main.bundleURL.appendingPathComponent("Contents")
        } else {
            guard let binary = Bundle.main.executableURL?.resolvingSymlinksInPath() else { return nil }
            var build = binary.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            if build.lastPathComponent == "out" { build.deleteLastPathComponent() }
            guard build.lastPathComponent == ".build" else { return nil }
            contents = build.deletingLastPathComponent().appendingPathComponent("vendor/CatchwindMLX/Contents")
        }
        let helper = contents.appendingPathComponent("Helpers/CatchwindMLX")
        guard FileManager.default.isExecutableFile(atPath: helper.path),
              (try? helper.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { return nil }
        return helper
    }()

    public var name: String {
        switch self {
        case .transcribe: "transcribe.cpp"
        case .phonon: "Phonon Core ML"
        case .sherpa: "sherpa-onnx"
        case .mlx: "MLX"
        }
    }

    func availableVersion(gguf: String, macOSMajor: Int) -> String? {
        switch self {
        case .transcribe: gguf
        case .phonon: macOSMajor >= 15 ? "1.0.0" : nil // Fermion C ABI 1
        case .sherpa: "2.0.4"
        case .mlx: macOSMajor >= 14 && Self.mlxHelper != nil ? "0.33.0" : nil
        }
    }
}

extension CatalogModel {
    public var detectsLanguage: Bool { backend == .phonon && languages.count > 1 }

    public var backend: SpeechBackend? {
        guard let kind = SpeechBackend(rawValue: (file as NSString).pathExtension.lowercased()),
              (kind == .transcribe) == (assets == nil) else { return nil }
        return kind
    }

    public func canRun(ggufVersion: String,
                       macOSMajor: Int = ProcessInfo.processInfo.operatingSystemVersion.majorVersion,
                       physicalMemory: UInt64 = ProcessInfo.processInfo.physicalMemory) -> Bool {
        if let minimumMemoryGiB, minimumMemoryGiB > Int(physicalMemory >> 30) { return false }
        guard let version = backend?.availableVersion(gguf: ggufVersion, macOSMajor: macOSMajor) else { return false }
        return RadarScorer.versionAtLeast(version, minEngine)
    }
}

extension RuntimeCatalog {
    /// Leave the rest of the app usable on Macs that predate an optional engine.
    public func availableOnThisMac(macOSMajor: Int = ProcessInfo.processInfo.operatingSystemVersion.majorVersion) -> RuntimeCatalog {
        var result = self
        result.models = models.filter { $0.canRun(ggufVersion: engineVersion, macOSMajor: macOSMajor) }
        return result
    }
}
