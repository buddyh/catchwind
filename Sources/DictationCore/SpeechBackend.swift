import Foundation

/// Catchwind picks the engine for each reviewed artifact. A filename alone
/// never makes an import eligible for download, a score or an alert.
public enum SpeechBackend: String, Sendable {
    case transcribe = "gguf"
    case phonon
    case sherpa

    public var name: String {
        switch self {
        case .transcribe: "transcribe.cpp"
        case .phonon: "Phonon Core ML"
        case .sherpa: "sherpa-onnx"
        }
    }

    func availableVersion(gguf: String, macOSMajor: Int) -> String? {
        switch self {
        case .transcribe: gguf
        case .phonon: macOSMajor >= 15 ? "1.0.0" : nil // Fermion C ABI 1
        case .sherpa: "2.0.4"
        }
    }
}

extension CatalogModel {
    public var backend: SpeechBackend? {
        guard let kind = SpeechBackend(rawValue: (file as NSString).pathExtension.lowercased()),
              (kind == .transcribe) == (assets == nil) else { return nil }
        return kind
    }

    public func canRun(ggufVersion: String, macOSMajor: Int = ProcessInfo.processInfo.operatingSystemVersion.majorVersion) -> Bool {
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
