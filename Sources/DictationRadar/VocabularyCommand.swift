import DictationCore
import Foundation

/// `DictationRadar vocab …`: read and edit the vocabulary from a terminal.
/// Made for coding agents as much as for people, so it prints plain text,
/// and exits with 1 when nothing was done.
enum VocabularyCommand {
    private static let usage = """
    usage: DictationRadar vocab <command>

      path                          print where the vocabulary file is
      list                          print every word and what it replaces
      add <word> [misheard form]…   add a word, or more forms to a word
      remove <word>                 remove a word
      test <text>                   print the text as a dictation would be corrected
      check                         print the lines that can't be used
    """

    static func run(arguments: [String]) -> Int32 {
        let file = ModelLocator.vocabularyFile
        let rest = Array(arguments.dropFirst())
        if arguments.isEmpty || arguments == ["help"] || arguments.contains("--help") || arguments.contains("-h") {
            print(usage)
            return 0
        }
        if let option = rest.first(where: { $0.hasPrefix("--") }), arguments.first == "add" {
            return fail("unknown option \(option)")
        }
        do {
            switch (arguments.first, rest.count) {
            case ("path", 0):
                print(file.url.path)
            case ("list", 0):
                for entry in Vocabulary(parsing: try file.text()).wordsWithForms {
                    print(entry.heard.isEmpty ? entry.word : "\(entry.word): \(entry.heard.joined(separator: ", "))")
                }
            case ("add", 1...):
                try file.add(rest[0], heard: Array(rest.dropFirst()))
                print("added \(rest[0])")
            case ("remove", 1):
                guard try file.remove(rest[0]) else { return fail("\(rest[0]) is not in the vocabulary") }
                print("removed \(rest[0])")
            case ("test", 1...):
                print(Vocabulary(parsing: try file.text()).corrected(rest.joined(separator: " ")))
            case ("check", 0):
                let vocabulary = Vocabulary(parsing: try file.text())
                for problem in vocabulary.problems { print(problem.description) }
                guard vocabulary.problems.isEmpty else { return 1 }
                print("ok, \(vocabulary.words.count) words")
            default:
                return fail(usage)
            }
            return 0
        } catch {
            return fail(error.localizedDescription)
        }
    }

    private static func fail(_ message: String) -> Int32 {
        FileHandle.standardError.write(Data((message + "\n").utf8))
        return 1
    }
}
