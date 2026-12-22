import Foundation

/// The user's own words. After a transcription, each misheard form in the text
/// is replaced with the correct spelling.
///
/// The file is plain text with one word per line:
///
///     # Names
///     Orchy: orchie, orky
///     LiveTab: live tab
///     Catchwind
///
/// Left of the colon is the correct spelling, right of it what the model writes
/// instead. A word on its own line only gets its capitals corrected.
public struct Vocabulary: Equatable, Sendable {
    public struct Entry: Equatable, Sendable, Identifiable {
        public var word: String
        public var heard: [String]
        /// Line number in the file, from 1.
        public var line: Int
        public var id: Int { line }
    }

    /// A line, or part of one, that was left out.
    public struct Problem: Equatable, Sendable, Identifiable {
        public var line: Int
        public var message: String
        public var id: String { "\(line) \(message)" }
        public var description: String { "Line \(line): \(message)" }
    }

    public static let maxLength = 80
    public static let maxHeard = 2000

    public private(set) var entries: [Entry] = []
    public private(set) var problems: [Problem] = []
    /// The correct spelling for each misheard form, by `key`.
    private var spelling: [String: String] = [:]

    public init(parsing text: String = "") {
        var owner: [String: Entry] = [:]
        for (index, line) in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).enumerated() {
            let number = index + 1
            guard let (word, heard) = Self.split(String(line)) else { continue }
            if let reason = Self.reasonToRefuse(word, isReplaced: heard.isEmpty) {
                problems.append(Problem(line: number, message: reason))
                continue
            }
            var entry = Entry(word: word, heard: [], line: number)
            for form in heard.isEmpty ? [word] : heard {
                let key = Self.key(form)
                if let reason = Self.reasonToRefuse(form, isReplaced: true) {
                    problems.append(Problem(line: number, message: reason))
                } else if let first = owner[key], first.word != word {
                    problems.append(Problem(line: number, message: "“\(form)” is already used for \(first.word) on line \(first.line)."))
                } else if owner.count >= Self.maxHeard {
                    problems.append(Problem(line: number, message: "The list is full, so “\(form)” was left out."))
                } else {
                    if owner[key] == nil { owner[key] = entry }
                    spelling[key] = word
                    if !heard.isEmpty { entry.heard.append(form) }
                }
            }
            if heard.isEmpty || !entry.heard.isEmpty { entries.append(entry) }
        }
        pattern = Self.pattern(for: spelling.keys)
    }

    /// The words themselves, for models that take a list of expected words.
    public var words: [String] {
        var seen = Set<String>()
        return entries.map(\.word).filter { seen.insert($0).inserted }
    }

    // MARK: Correcting text

    private var pattern: Pattern?

    /// Compiled once per file, because it runs after every dictation.
    private struct Pattern: Equatable, @unchecked Sendable {
        let regex: NSRegularExpression // immutable and safe to share
    }

    /// Replace misheard forms. Whole words only, in any case. The longest form
    /// wins, and a replacement is never replaced again.
    public func corrected(_ text: String) -> String {
        guard let regex = pattern?.regex else { return text }
        let source = text as NSString
        var result = "", end = 0
        for match in regex.matches(in: text, range: NSRange(location: 0, length: source.length)) {
            let found = source.substring(with: match.range)
            result += source.substring(with: NSRange(location: end, length: match.range.location - end))
            result += spelling[Self.key(found)] ?? found
            end = NSMaxRange(match.range)
        }
        return result + source.substring(from: end)
    }

    private static func pattern(for keys: some Collection<String>) -> Pattern? {
        guard !keys.isEmpty else { return nil }
        let forms = keys.sorted { ($0.count, $0) > ($1.count, $1) }.map { key in
            // Between words, a space and a hyphen are the same: models write either.
            key.split(separator: " ").map { NSRegularExpression.escapedPattern(for: String($0)) }.joined(separator: "[\\s\\-]+")
        }
        let regex = try? NSRegularExpression(pattern: "(?<![\\p{L}\\p{M}\\p{N}_])(?:\(forms.joined(separator: "|")))(?![\\p{L}\\p{M}\\p{N}_])",
                                             options: .caseInsensitive)
        return regex.map(Pattern.init)
    }

    /// What two spellings share when only case, spaces or hyphens differ.
    static func key(_ form: String) -> String {
        form.lowercased().split { $0.isWhitespace || $0 == "-" }.joined(separator: " ")
    }

    // MARK: Lines

    /// The word and its misheard forms, or nil for a blank line or a comment.
    private static func split(_ line: String) -> (word: String, heard: [String])? {
        let line = line.trimmingCharacters(in: .whitespacesAndNewlines.union(["\u{FEFF}"]))
        guard !line.isEmpty, !line.hasPrefix("#") else { return nil }
        let parts = line.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
        let heard = parts.count < 2 ? [] : parts[1].split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        return (parts[0].trimmingCharacters(in: .whitespaces), heard.filter { !$0.isEmpty })
    }

    private static func reasonToRefuse(_ form: String, isReplaced: Bool) -> String? {
        if form.isEmpty { return "The correct spelling is missing before the colon." }
        if form.count > maxLength { return "“\(form.prefix(20))…” is longer than \(maxLength) characters." }
        if form.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) {
            return "Tabs and control characters can't be used."
        }
        // One letter would change far too much text.
        if isReplaced, form.unicodeScalars.filter({ CharacterSet.alphanumerics.contains($0) }).count < 2 {
            return "“\(form)” is too short. Use at least two letters or digits."
        }
        return nil
    }

    // MARK: Editing

    public struct EditError: Error, Equatable, LocalizedError {
        public var errorDescription: String?
    }

    /// The text with this word added. Forms are added to the word's line when it
    /// has one. Comments and all other lines stay as they are.
    public static func adding(_ word: String, heard: [String], to text: String) throws -> String {
        let word = word.trimmingCharacters(in: .whitespacesAndNewlines)
        let heard = heard.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        if word.hasPrefix("#") || word.contains(":") { throw EditError(errorDescription: "A word can't start with # or contain a colon.") }
        let reasons = [reasonToRefuse(word, isReplaced: heard.isEmpty)] + heard.map { reasonToRefuse($0, isReplaced: true) }
        if let reason = reasons.compactMap({ $0 }).first { throw EditError(errorDescription: reason) }
        if heard.contains(where: { $0.contains(",") }) { throw EditError(errorDescription: "Use a separate entry for each misheard form.") }

        var lines = text.isEmpty ? [] : text.components(separatedBy: "\n")
        let index = lines.firstIndex { split($0)?.word == word }
        var forms = index.flatMap { split(lines[$0])?.heard } ?? []
        // A word on its own line has its capitals corrected. Keep that when it gets forms.
        if index != nil, forms.isEmpty, !heard.isEmpty { forms = [word.lowercased()] }
        for form in heard where !forms.contains(where: { key($0) == key(form) }) { forms.append(form) }
        let line = forms.isEmpty ? word : "\(word): \(forms.joined(separator: ", "))"
        if let index {
            lines[index] = line
        } else {
            if lines.last == "" { lines.removeLast() }
            lines += [line, ""]
        }

        let result = lines.joined(separator: "\n")
        let before = Set(Vocabulary(parsing: text).problems.map(\.message))
        if let new = Vocabulary(parsing: result).problems.first(where: { !before.contains($0.message) }) {
            throw EditError(errorDescription: new.message)
        }
        return result
    }

    /// The text without any line for this word, or nil when there is none.
    public static func removing(_ word: String, from text: String) -> String? {
        let lines = text.components(separatedBy: "\n")
        let kept = lines.filter { split($0)?.word != word }
        return kept.count == lines.count ? nil : kept.joined(separator: "\n")
    }
}
