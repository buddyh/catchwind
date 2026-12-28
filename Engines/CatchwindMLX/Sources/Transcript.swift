import Foundation

/// The upstream decoder inserts an ASCII space between all 15-second chunks.
/// Use its original segments with the same boundary rules as the host.
func joinedTranscript(segments: [[String: Any]]?, fallback: String, language: String) -> String {
    let trim = CharacterSet.whitespacesAndNewlines
    guard let segments, !segments.isEmpty else { return fallback.trimmingCharacters(in: trim) }
    var chunks: [String] = []
    for segment in segments {
        guard let text = segment["text"] as? String else { return fallback.trimmingCharacters(in: trim) }
        let chunk = text.trimmingCharacters(in: trim)
        if !chunk.isEmpty { chunks.append(chunk) }
    }
    return chunks.joined(separator: ["Chinese", "Japanese", "Thai"].contains(language) ? "" : " ")
}
