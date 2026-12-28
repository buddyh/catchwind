import Foundation

/// Load only a pinned runtime embedded with the executable. Model directories and
/// the working directory are never searched for code.
final class NativeSpeechLibrary: @unchecked Sendable {
    enum Failure: LocalizedError {
        case unavailable
        var errorDescription: String? {
            "This copy of Catchwind is missing a speech engine. Download the complete app and try again."
        }
    }

    private let handle: UnsafeMutableRawPointer

    init(_ name: String) throws {
        guard ["libphonon_coreml.dylib", "libonnxruntime.dylib", "libsherpa-onnx-c-api.dylib"].contains(name),
              let folder = Self.directory,
              let handle = dlopen(folder.appendingPathComponent(name).path, RTLD_NOW | RTLD_LOCAL) else {
            throw Failure.unavailable
        }
        self.handle = handle
    }

    /// An installed app never falls back to development files.
    private static var directory: URL? {
        if Bundle.main.bundleURL.pathExtension == "app" {
            return Bundle.main.privateFrameworksURL
        }
        // Support both SwiftPM layouts: .build/<triple>/<config> and .build/out/Products/<config>.
        guard let executable = Bundle.main.executableURL?.resolvingSymlinksInPath() else { return nil }
        var build = executable.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        if build.lastPathComponent == "out" { build.deleteLastPathComponent() }
        guard build.lastPathComponent == ".build" else { return nil }
        return build.deletingLastPathComponent().appendingPathComponent("vendor")
    }

    func symbol<T>(_ name: String, as type: T.Type) throws -> T {
        guard let address = dlsym(handle, name) else { throw Failure.unavailable }
        return unsafeBitCast(address, to: type)
    }

    deinit { dlclose(handle) }
}
