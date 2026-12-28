import Foundation
import Hub
import MLX
import Tokenizers

/// Only the two pinned layouts in the runtime catalog are accepted.
public enum QwenLayout: Sendable {
    case qwen4Bit
    case aispeechBF16

    func tokenizer(in directory: URL) throws -> Tokenizers.Tokenizer {
        switch self {
        case .qwen4Bit:
            return try Qwen3ASRModel.localTokenizer(in: directory)
        case .aispeechBF16:
            return try AutoTokenizer.from(
                tokenizerConfig: YYJSONParser.parseToConfig(
                    Data(contentsOf: directory.appendingPathComponent("tokenizer_config.json"))),
                tokenizerData: YYJSONParser.parseToConfig(
                    Data(contentsOf: directory.appendingPathComponent("tokenizer.json")))
            )
        }
    }

    /// Restore Qwen's original namespace for Transformers-native checkpoints.
    /// The upstream sanitizer recognizes "thinker." and transposes the three
    /// convolution kernels from PyTorch order. No on-disk conversion occurs.
    func weightNames(_ tensors: [String: MLXArray]) throws -> [String: MLXArray] {
        guard self == .aispeechBF16 else { return tensors }
        let prefixes = [
            ("model.audio_tower.", "thinker.audio_tower."),
            ("model.language_model.", "thinker.model."),
            ("model.multi_modal_projector.linear_1.", "thinker.audio_tower.proj1."),
            ("model.multi_modal_projector.linear_2.", "thinker.audio_tower.proj2."),
        ]
        guard tensors.count == 707 else { throw CocoaError(.fileReadCorruptFile) }
        var mapped: [String: MLXArray] = [:]
        for (key, value) in tensors {
            guard value.dtype == .bfloat16,
                  let (prefix, replacement) = prefixes.first(where: { key.hasPrefix($0.0) }) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            let name = replacement + key.dropFirst(prefix.count)
            guard mapped.updateValue(value, forKey: name) == nil else { throw CocoaError(.fileReadCorruptFile) }
        }
        return mapped
    }
}
