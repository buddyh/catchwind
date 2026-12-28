import Foundation

/// Word errors of a transcript against the text that was read aloud.
public struct WordErrors: Equatable, Sendable {
    /// Substitutions, deletions and insertions.
    public var errors: Int
    /// Words in the reference text.
    public var words: Int

    public init(errors: Int, words: Int) {
        self.errors = errors
        self.words = words
    }

    public static let zero = WordErrors(errors: 0, words: 0)

    /// Word error rate in percent, the unit the leaderboard uses. 0 when there are no words.
    public var percent: Double { words == 0 ? 0 : 100 * Double(errors) / Double(words) }

    public static func + (lhs: WordErrors, rhs: WordErrors) -> WordErrors {
        WordErrors(errors: lhs.errors + rhs.errors, words: lhs.words + rhs.words)
    }
}

/// Word error rate as speech benchmarks count it: the word-level edit
/// distance between the reference and the transcript, after both are
/// normalized the same way.
public enum WordErrorRate {
    /// Lowercase, accents removed, curly apostrophes made straight, hyphens and dashes split
    /// words, other punctuation removed, whitespace collapsed.
    public static func normalize(_ text: String) -> [String] {
        var cleaned = ""
        for scalar in text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).lowercased().unicodeScalars {
            switch scalar {
            case "\u{2019}", "\u{2018}", "'":
                cleaned.unicodeScalars.append("'")
            case "-", "\u{2010}", "\u{2011}", "\u{2012}", "\u{2013}", "\u{2014}", "/":
                cleaned.unicodeScalars.append(" ")
            default:
                if CharacterSet.alphanumerics.contains(scalar) || CharacterSet.whitespacesAndNewlines.contains(scalar) {
                    cleaned.unicodeScalars.append(scalar)
                }
            }
        }
        return cleaned.split(whereSeparator: { $0.isWhitespace })
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "'")) }
            .filter { !$0.isEmpty }
    }

    public static func errors(reference: String, hypothesis: String) -> WordErrors {
        let ref = normalize(reference)
        let hyp = normalize(hypothesis)
        return WordErrors(errors: editDistance(ref, hyp), words: ref.count)
    }

    static func editDistance(_ a: [String], _ b: [String]) -> Int {
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var previous = Array(0...b.count)
        var current = [Int](repeating: 0, count: b.count + 1)
        for i in 1...a.count {
            current[0] = i
            for j in 1...b.count {
                let cost = a[i - 1] == b[j - 1] ? 0 : 1
                current[j] = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + cost)
            }
            swap(&previous, &current)
        }
        return previous[b.count]
    }
}
