import CryptoKit
import Darwin
import Foundation
import MLX
import MLXAudioSTT

enum ModelError: Error {
    case invalidAsset
}

struct Checkpoint: Sendable {
    let name: String
    let layout: QwenLayout
    let languages: Set<String>
    let files: [(name: String, bytes: Int, sha256: String)]
}

/// Match a single approved layout before opening model assets. Some clients
/// supply a staging directory, so verify the contents even without a .mlx name.
private func verify(_ directory: URL) throws -> Checkpoint {
    let info = try directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
    guard info.isDirectory == true, info.isSymbolicLink != true else { throw ModelError.invalidAsset }
    var files = Set(try FileManager.default.contentsOfDirectory(atPath: directory.path))
    if files.remove(".DS_Store") != nil {
        // Finder metadata is never an input. Inspect its type without following links or opening it.
        var metadata = stat()
        guard lstat(directory.appendingPathComponent(".DS_Store").path, &metadata) == 0,
              metadata.st_mode & S_IFMT == S_IFREG else { throw ModelError.invalidAsset }
    }
    let matches = checkpoints.filter { candidate in
        (directory.pathExtension != "mlx" || directory.lastPathComponent == candidate.name)
            && Set(candidate.files.map(\.name)) == files
    }
    guard matches.count == 1, let checkpoint = matches.first else { throw ModelError.invalidAsset }
    for asset in checkpoint.files {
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
    return checkpoint
}

/// One selected model per child process. Model loading and all inference are serialized.
struct LocalModel {
    private let model: Qwen3ASRModel
    let languages: Set<String>

    init(directory: URL) async throws {
        let checkpoint = try verify(directory)
        languages = checkpoint.languages
        Memory.cacheLimit = 64 * 1024 * 1024
        model = try await Qwen3ASRModel.fromModelDirectory(directory, layout: checkpoint.layout)
        // Exercise both encoder and decoder before the app enables the mic.
        let warmup = MLXArray.zeros([16_000], type: Float.self)
        _ = model.generate(audio: warmup, maxTokens: 2, temperature: 0, language: "English")
        Memory.clearCache()
    }

    func transcribe(_ request: Request) throws -> String {
        // Silent PCM can produce plausible text from an autoregressive model.
        guard request.samples.contains(where: { abs($0) > 0.00005 }) else { return "" }
        let windows = splitAudioIntoChunks(
            MLXArray(request.samples), sampleRate: model.sampleRate, chunkDuration: 15
        ).map(\.0)
        return try completeTranscript(windows, language: request.language, split: subdivide) { audio, limit in
            // The wire accepts at most 30 seconds. Keep the decoder's own splitter inactive
            // so its generation count applies to exactly one segment.
            let result = model.generate(
                audio: audio, maxTokens: limit, temperature: 0, language: request.language, chunkDuration: 31
            )
            guard result.segments?.count == 1 else { throw TranscriptError.unexpectedSegmentCount }
            return (result.text, result.generationTokens)
        }
    }

    /// Cut once near the quietest midpoint. Both children must retain at least one second.
    private func subdivide(_ audio: MLXArray) -> (MLXArray, MLXArray)? {
        let count = audio.dim(0)
        let rate = model.sampleRate
        guard count >= 2 * rate else { return nil }
        let half = Float(count) / Float(2 * rate)
        let cuts = splitAudioIntoChunks(
            audio, sampleRate: rate, chunkDuration: half, minChunkDuration: 0,
            searchExpandSec: min(half / 4, half - 1)
        )
        guard let cut = cuts.first?.0.dim(0), cut >= rate, count - cut >= rate else { return nil }
        return (audio[0..<cut], audio[cut..<count])
    }
}
