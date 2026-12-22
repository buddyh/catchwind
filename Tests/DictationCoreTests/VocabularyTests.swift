import Foundation
import Testing
@testable import DictationCore

@Suite struct VocabularyTests {
    let sample = Vocabulary(parsing: """
    # Names
    Orchy: orchie, orky

    LiveTab: live tab, lifetab
    Catchwind
    C#: see sharp
    """)

    @Test func parsesEntriesAndSkipsComments() {
        #expect(sample.problems.isEmpty)
        #expect(sample.words == ["Orchy", "LiveTab", "Catchwind", "C#"])
        #expect(sample.entries[1] == .init(word: "LiveTab", heard: ["live tab", "lifetab"], line: 4))
        #expect(sample.entries[2].heard.isEmpty)
    }

    @Test(arguments: [
        ("Open Orchie and ORKY.", "Open Orchy and Orchy."),
        ("orchie's dashboard", "Orchy's dashboard"),
        ("a live tab, a live-tab and a Live  Tab", "a LiveTab, a LiveTab and a LiveTab"),
        ("go live - tab over", "go live - tab over"),
        ("(catchwind)", "(Catchwind)"),
        ("I write see sharp.", "I write C#."),
        ("orkyish porky orky2 orky_x", "orkyish porky orky2 orky_x"), // whole words only
        ("orchy", "orchy"), // only listed forms change once a word has forms
        ("", ""),
        ("Café orky 🙂 orky", "Café Orchy 🙂 Orchy"),
    ])
    func corrects(_ text: String, _ expected: String) {
        #expect(sample.corrected(text) == expected)
    }

    @Test func longestFormWinsAndResultsAreNotReplacedAgain() {
        let v = Vocabulary(parsing: "Tab Pro: tab\nLiveTab: live tab\nApple: tab pro")
        #expect(v.corrected("live tab and tab") == "LiveTab and Tab Pro")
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
        let v = Vocabulary(parsing: "Priya: pria\nOrchy\nPriya: preeya, pria")
        #expect(v.wordsWithForms.map(\.word) == ["Priya", "Orchy"])
        #expect(v.wordsWithForms[0].heard == ["pria", "preeya"])
    }

    @Test(arguments: ["\n", "\r\n", "\r", "\u{2028}"])
    func editsWorkWithAnyLineEnd(_ end: String) throws {
        let text = ["Orchy: orky", "Seshy: seshi", "Last", ""].joined(separator: end)
        #expect(Vocabulary.removing("Orchy", from: text) == ["Seshy: seshi", "Last", ""].joined(separator: end))
        #expect(try Vocabulary.adding("Orchy", heard: ["orkie"], to: text)
            == ["Orchy: orky, orkie", "Seshy: seshi", "Last", ""].joined(separator: end))
        #expect(try Vocabulary(parsing: Vocabulary.adding("New", heard: [], to: text)).words == ["Orchy", "Seshy", "Last", "New"])
    }

    @Test func aWordWithACommaIsNotSplit() throws {
        let text = try Vocabulary.adding("Foo, Inc.", heard: ["foo ink"], to: "Foo, Inc.\n")
        #expect(Vocabulary(parsing: text).corrected("the foo of foo ink") == "the foo of Foo, Inc.")
    }

    @Test func addingRefusesAFormThatAlreadyHasThatProblem() {
        #expect(throws: Vocabulary.EditError.self) {
            try Vocabulary.adding("Foo", heard: ["orky"], to: "Orchy: orky\nSeshy: orky\n")
        }
    }

    @Test func badLinesAreReportedAndTheRestWork() {
        let v = Vocabulary(parsing: "Orchy: orky\n: nothing\nA: ay\nSeshy: orky, seshi, x\n" + String(repeating: "z", count: 81))
        #expect(v.problems.map(\.line) == [2, 4, 4, 5])
        #expect(v.corrected("orky seshi x") == "Orchy Seshy x")
        #expect(v.problems[1].message == "“orky” is already used for Orchy on line 1.")
    }

    @Test func windowsLineEndsAndAByteOrderMarkAreFine() {
        let v = Vocabulary(parsing: "\u{FEFF}Orchy: orky\r\nSeshy: seshi\r\n")
        #expect(v.problems.isEmpty)
        #expect(v.words == ["Orchy", "Seshy"])
        #expect(v.entries.map(\.line) == [1, 2])
    }

    @Test func addingKeepsEverythingElse() throws {
        let text = "# Names\nOrchy: orky\n\n# Tools\nCatchwind\n"
        #expect(try Vocabulary.adding("Orchy", heard: ["orchie", "ORKY"], to: text)
            == "# Names\nOrchy: orky, orchie\n\n# Tools\nCatchwind\n")
        #expect(try Vocabulary.adding("Seshy", heard: ["seshi"], to: text) == text + "Seshy: seshi\n")
        #expect(try Vocabulary.adding("Seshy", heard: [], to: "Orchy") == "Orchy\nSeshy\n")
        #expect(try Vocabulary.adding("Catchwind", heard: ["catch wind"], to: text)
            == "# Names\nOrchy: orky\n\n# Tools\nCatchwind: catchwind, catch wind\n")
        #expect(try Vocabulary.adding("Orchy", heard: ["orky"], to: text) == text)
    }

    @Test func addingRefusesWhatWouldNotWork() {
        for (word, heard) in [("Seshy", ["orky"]), ("", []), ("#tag", []), ("a:b", []), ("Seshy", ["s"]),
                              ("Seshy", ["a, b"]), ("two\nlines", [])] as [(String, [String])] {
            #expect(throws: Vocabulary.EditError.self) { try Vocabulary.adding(word, heard: heard, to: "Orchy: orky") }
        }
    }

    @Test func removing() {
        #expect(Vocabulary.removing("Orchy", from: "# a\nOrchy: orky\nSeshy\n") == "# a\nSeshy\n")
        #expect(Vocabulary.removing("Other", from: "Orchy") == nil)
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
        try file.add("Orchy", heard: ["orky"])
        #expect(try file.text().hasPrefix("# Catchwind vocabulary."))
        #expect(Vocabulary(parsing: try file.text()).words == ["Orchy"])
        #expect(try FileManager.default.attributesOfItem(atPath: file.url.path)[.posixPermissions] as? Int == 0o600)
        #expect(try file.remove("Orchy"))
        #expect(try !file.remove("Orchy"))
        #expect(Vocabulary(parsing: try file.text()) == Vocabulary(parsing: VocabularyFile.header))
    }

    @Test func aFileThatIsNotTextIsNeverReplaced() throws {
        let file = VocabularyFile(url: try folder().appendingPathComponent("v.txt"))
        let bytes = Data([0xFF, 0xFE, 0x41, 0x00])
        try bytes.write(to: file.url)
        #expect(throws: VocabularyFile.FileError.notText) { try file.add("Orchy", heard: []) }
        #expect(try Data(contentsOf: file.url) == bytes)
    }

    @Test func editsFollowALink() throws {
        let dir = try folder()
        let real = dir.appendingPathComponent("real.txt"), link = dir.appendingPathComponent("link.txt")
        try Data("Orchy\n".utf8).write(to: real)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        try VocabularyFile(url: link).add("Seshy", heard: [])
        #expect(try String(contentsOf: real, encoding: .utf8) == "Orchy\nSeshy\n")
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: link.path) == real.path)
    }

    @Test func aLinkToAMissingFileMakesThatFile() throws {
        let dir = try folder()
        let link = dir.appendingPathComponent("link.txt")
        try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: "real.txt")
        try VocabularyFile(url: link).add("Orchy", heard: [])
        let real = dir.appendingPathComponent("real.txt").path
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: link.path) == "real.txt")
        #expect(try FileManager.default.attributesOfItem(atPath: real)[.posixPermissions] as? Int == 0o600)
    }

    @Test func aReadOnlyFileIsNotChanged() throws {
        let file = VocabularyFile(url: try folder().appendingPathComponent("v.txt"))
        try Data("Orchy\n".utf8).write(to: file.url)
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: file.url.path)
        #expect(throws: VocabularyFile.FileError.notWritable) { try file.add("Seshy", heard: []) }
        #expect(try file.text() == "Orchy\n")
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
        try file.add("Orchy", heard: [])
        #expect(cache.current().words == ["Orchy"])
        try Data([0xFF, 0xFE]).write(to: file.url)
        #expect(cache.current().words == ["Orchy"])
        #expect(cache.failure != nil)
        try Data("Seshy".utf8).write(to: file.url)
        #expect(cache.current().words == ["Seshy"])
        #expect(cache.failure == nil)
    }
}
