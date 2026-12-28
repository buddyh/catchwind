import CryptoKit
import Darwin
import Foundation
import MLX
import MLXAudioSTT

enum ModelError: Error {
    case invalidAsset
}

/// The five supported model files are pinned by the build-time manifest. Only
/// those names reach the loader, which never enumerates unrelated local files.
private func verify(_ directory: URL) throws {
    for asset in requiredAssets {
        let file = directory.appendingPathComponent(asset.name)
        let fd = open(file.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else { throw ModelError.invalidAsset }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_size == asset.bytes else { throw ModelError.invalidAsset }
        var hasher = SHA256()
        var buffer = [UInt8](repeating: 0, count: 1_048_576)
        var remaining = asset.bytes
        while remaining > 0 {
            let count = buffer.withUnsafeMutableBytes {
                Darwin.read(fd, $0.baseAddress, min($0.count, remaining))
            }
            if count == -1 && errno == EINTR { continue }
            guard count > 0 else { throw ModelError.invalidAsset }
            buffer.withUnsafeBytes { hasher.update(bufferPointer: UnsafeRawBufferPointer(rebasing: $0[..<count])) }
            remaining -= count
        }
        let digest = hasher.finalize().map { String(format: "%02x", $0) }.joined()
        guard digest == asset.sha256 else { throw ModelError.invalidAsset }
    }
}

/// One selected model per child process. Model loading and all inference are serialized.
struct LocalModel {
    private let model: Qwen3ASRModel

    init(directory: URL) async throws {
        try verify(directory)
        Memory.cacheLimit = 64 * 1024 * 1024
        model = try await Qwen3ASRModel.fromModelDirectory(directory)
        // Exercise both encoder and decoder before the app enables the mic.
        let warmup = MLXArray.zeros([16_000], type: Float.self)
        _ = model.generate(audio: warmup, maxTokens: 2, temperature: 0, language: "English")
        Memory.clearCache()
    }

    func transcribe(_ request: Request) -> String {
        // Silent PCM can produce plausible text from an autoregressive model.
        guard request.samples.contains(where: { abs($0) > 0.00005 }) else { return "" }
        let result = model.generate(
            audio: MLXArray(request.samples), maxTokens: 384, temperature: 0,
            language: request.language, chunkDuration: 15
        )
        return result.text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
