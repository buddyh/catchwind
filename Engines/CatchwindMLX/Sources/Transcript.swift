import Foundation

enum TranscriptError: Error {
    case outputTruncated, unexpectedSegmentCount
}

/// The decoder excludes its end token from the count. At the limit the text is
/// only a prefix. Replace that whole window and send nothing if recovery fails.
func completeTranscript<Window>(
    _ windows: [Window], language: String, tokenLimit: Int = 384,
    split: (Window) -> (Window, Window)?,
    decode: (Window, Int) throws -> (text: String, tokens: Int)
) throws -> String {
    var chunks: [String] = []
    func append(_ window: Window) throws {
        let result = try decode(window, tokenLimit)
        if result.tokens >= tokenLimit {
            guard let (left, right) = split(window) else { throw TranscriptError.outputTruncated }
            try append(left)
            try append(right)
            return
        }
        let chunk = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !chunk.isEmpty { chunks.append(chunk) }
    }
    for window in windows { try append(window) }
    return chunks.joined(separator: ["Chinese", "Japanese", "Thai"].contains(language) ? "" : " ")
}
