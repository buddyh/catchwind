import Foundation
import Testing
@testable import DictationCore

@Suite struct VocabularyTests {
    let sample = Vocabulary(parsing: """
    # Names
    Riley: rilee, rylee

    QuickTime: quick time, quicktyme
    Catchwind
    C#: see sharp
    """)

    @Test func parsesEntriesAndSkipsComments() {
        #expect(sample.problems.isEmpty)
        #expect(sample.words == ["Riley", "QuickTime", "Catchwind", "C#"])
        #expect(sample.entries[1] == .init(word: "QuickTime", heard: ["quick time", "quicktyme"], line: 4))
        #expect(sample.entries[2].heard.isEmpty)
    }

    @Test(arguments: [
        ("Open Rilee and RYLEE.", "Open Riley and Riley."),
        ("rilee's dashboard", "Riley's dashboard"),
        ("a quick time, a quick-time and a Quick  Time", "a QuickTime, a QuickTime and a QuickTime"),
        ("go quick - time over", "go quick - time over"),
        ("(catchwind)", "(Catchwind)"),
        ("I write see sharp.", "I write C#."),
        ("ryleeish prylee rylee2 rylee_x", "ryleeish prylee rylee2 rylee_x"), // whole words only
        ("riley", "riley"), // only listed forms change once a word has forms
        ("", ""),
        ("Café rylee 🙂 rylee", "Café Riley 🙂 Riley"),
    ])
    func corrects(_ text: String, _ expected: String) {
        #expect(sample.corrected(text) == expected)
    }

    @Test func longestFormWinsAndResultsAreNotReplacedAgain() {
        let v = Vocabulary(parsing: "Time Pro: time\nQuickTime: quick time\nApple: time pro")
        #expect(v.corrected("quick time and time") == "QuickTime and Time Pro")
    }

    @Test func formsAreLiteral() {
        let v = Vocabulary(parsing: "Node.js: node.js, no de$1\nAC/DC: a.c")
        #expect(v.corrected("nodexjs node.js no de$1 abc") == "nodexjs Node.js Node.js abc")
    }

    @Test func lookAlikeCharactersMatch() {
        let v = Vocabulary(parsing: "O’Brien: o’brian\nRene\u{301}e: rene\u{301}\n")
        #expect(v.corrected("o'brian and o’brian") == "O’Brien and O’Brien")
        #expect(v.corrected("ren\u{E9}") == "Ren\u{E9}e")
    }

    @Test func aWordOnTwoLinesIsOneRow() {
        let v = Vocabulary(parsing: "Priya: pria\nRiley\nPriya: preeya, pria")
        #expect(v.wordsWithForms.map(\.word) == ["Priya", "Riley"])
        #expect(v.wordsWithForms[0].heard == ["pria", "preeya"])
    }

    @Test(arguments: ["\n", "\r\n", "\r", "\u{2028}"])
    func editsWorkWithAnyLineEnd(_ end: String) throws {
        let text = ["Riley: rylee", "Mira: meera", "Last", ""].joined(separator: end)
        #expect(Vocabulary.removing("Riley", from: text) == ["Mira: meera", "Last", ""].joined(separator: end))
        #expect(try Vocabulary.adding("Riley", heard: ["rylie"], to: text)
            == ["Riley: rylee, rylie", "Mira: meera", "Last", ""].joined(separator: end))
        #expect(try Vocabulary(parsing: Vocabulary.adding("New", heard: [], to: text)).words == ["Riley", "Mira", "Last", "New"])
    }

    @Test func aWordWithACommaIsNotSplit() throws {
        let text = try Vocabulary.adding("Foo, Inc.", heard: ["foo ink"], to: "Foo, Inc.\n")
        #expect(Vocabulary(parsing: text).corrected("the foo of foo ink") == "the foo of Foo, Inc.")
    }

    @Test func addingRefusesAFormThatAlreadyHasThatProblem() {
        #expect(throws: Vocabulary.EditError.self) {
            try Vocabulary.adding("Foo", heard: ["rylee"], to: "Riley: rylee\nMira: rylee\n")
        }
    }

    @Test func badLinesAreReportedAndTheRestWork() {
        let v = Vocabulary(parsing: "Riley: rylee\n: nothing\nA: ay\nMira: rylee, meera, x\n" + String(repeating: "z", count: 81))
        #expect(v.problems.map(\.line) == [2, 4, 4, 5])
        #expect(v.corrected("rylee meera x") == "Riley Mira x")
        #expect(v.problems[1].message == "“rylee” is already used for Riley on line 1.")
    }

    @Test func windowsLineEndsAndAByteOrderMarkAreFine() {
        let v = Vocabulary(parsing: "\u{FEFF}Riley: rylee\r\nMira: meera\r\n")
        #expect(v.problems.isEmpty)
        #expect(v.words == ["Riley", "Mira"])
        #expect(v.entries.map(\.line) == [1, 2])
    }

    @Test func addingKeepsEverythingElse() throws {
        let text = "# Names\nRiley: rylee\n\n# Tools\nCatchwind\n"
        #expect(try Vocabulary.adding("Riley", heard: ["rilee", "RYLEE"], to: text)
            == "# Names\nRiley: rylee, rilee\n\n# Tools\nCatchwind\n")
        #expect(try Vocabulary.adding("Mira", heard: ["meera"], to: text) == text + "Mira: meera\n")
        #expect(try Vocabulary.adding("Mira", heard: [], to: "Riley") == "Riley\nMira\n")
        #expect(try Vocabulary.adding("Catchwind", heard: ["catch wind"], to: text)
            == "# Names\nRiley: rylee\n\n# Tools\nCatchwind: catchwind, catch wind\n")
        #expect(try Vocabulary.adding("Riley", heard: ["rylee"], to: text) == text)
    }

    @Test func addingRefusesWhatWouldNotWork() {
        for (word, heard) in [("Mira", ["rylee"]), ("", []), ("#tag", []), ("a:b", []), ("Mira", ["s"]),
                              ("Mira", ["a, b"]), ("two\nlines", [])] as [(String, [String])] {
            #expect(throws: Vocabulary.EditError.self) { try Vocabulary.adding(word, heard: heard, to: "Riley: rylee") }
        }
    }

    @Test func removing() {
        #expect(Vocabulary.removing("Riley", from: "# a\nRiley: rylee\nMira\n") == "# a\nMira\n")
        #expect(Vocabulary.removing("Other", from: "Riley") == nil)
    }

    @Test func aFullListIsFast() {
        let v = Vocabulary(parsing: (0..<Vocabulary.maxHeard).map { "Word\($0): form \($0) heard" }.joined(separator: "\n"))
        let text = String(repeating: "This is an ordinary sentence with form 42 heard in it. ", count: 40)
        let time = ContinuousClock().measure { #expect(v.corrected(text).contains("with Word42 in it")) }
        #expect(time < .seconds(1))
    }
}

@Suite struct VocabularyFileTests {
    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("vocabulary-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test func addCreatesAPrivateFileWithInstructions() throws {
        let file = VocabularyFile(url: try folder().appendingPathComponent("sub/vocabulary.txt"))
        #expect(try file.text() == "")
        try file.add("Riley", heard: ["rylee"])
        #expect(try file.text().hasPrefix("# Catchwind vocabulary."))
        #expect(Vocabulary(parsing: try file.text()).words == ["Riley"])
        #expect(try FileManager.default.attributesOfItem(atPath: file.url.path)[.posixPermissions] as? Int == 0o600)
        #expect(try file.remove("Riley"))
        #expect(try !file.remove("Riley"))
        #expect(Vocabulary(parsing: try file.text()) == Vocabulary(parsing: VocabularyFile.header))
    }

    @Test func aFileThatIsNotTextIsNeverReplaced() throws {
        let file = VocabularyFile(url: try folder().appendingPathComponent("v.txt"))
        let bytes = Data([0xFF, 0xFE, 0x41, 0x00])
        try bytes.write(to: file.url)
        #expect(throws: VocabularyFile.FileError.notText) { try file.add("Riley", heard: []) }
        #expect(try Data(contentsOf: file.url) == bytes)
    }

    @Test func editsFollowALink() throws {
        let dir = try folder()
        let real = dir.appendingPathComponent("real.txt"), link = dir.appendingPathComponent("link.txt")
        try Data("Riley\n".utf8).write(to: real)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        try VocabularyFile(url: link).add("Mira", heard: [])
        #expect(try String(contentsOf: real, encoding: .utf8) == "Riley\nMira\n")
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: link.path) == real.path)
    }

    @Test func aLinkToAMissingFileMakesThatFile() throws {
        let dir = try folder()
        let link = dir.appendingPathComponent("link.txt")
        try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: "real.txt")
        try VocabularyFile(url: link).add("Riley", heard: [])
        let real = dir.appendingPathComponent("real.txt").path
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: link.path) == "real.txt")
        #expect(try FileManager.default.attributesOfItem(atPath: real)[.posixPermissions] as? Int == 0o600)
    }

    @Test func aReadOnlyFileIsNotChanged() throws {
        let file = VocabularyFile(url: try folder().appendingPathComponent("v.txt"))
        try Data("Riley\n".utf8).write(to: file.url)
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: file.url.path)
        #expect(throws: VocabularyFile.FileError.notWritable) { try file.add("Mira", heard: []) }
        #expect(try file.text() == "Riley\n")
    }

    @Test func editsAtTheSameTimeAllCount() async throws {
        let file = VocabularyFile(url: try folder().appendingPathComponent("v.txt"))
        try await withThrowingTaskGroup(of: Void.self) { group in
            for i in 0..<20 { group.addTask { try file.add("Word\(i)", heard: []) } }
            try await group.waitForAll()
        }
        #expect(Set(Vocabulary(parsing: try file.text()).words).count == 20)
    }

    @Test func theCacheSeesChangesAndKeepsTheLastGoodList() throws {
        let file = VocabularyFile(url: try folder().appendingPathComponent("v.txt"))
        let cache = VocabularyCache(file: file)
        #expect(cache.current().words.isEmpty)
        try file.add("Riley", heard: [])
        #expect(cache.current().words == ["Riley"])
        try Data([0xFF, 0xFE]).write(to: file.url)
        #expect(cache.current().words == ["Riley"])
        #expect(cache.failure != nil)
        try Data("Mira".utf8).write(to: file.url)
        #expect(cache.current().words == ["Mira"])
        #expect(cache.failure == nil)
    }
}
