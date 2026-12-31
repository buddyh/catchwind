import CSherpa
import Foundation
import Testing
import TranscribeCpp
@testable import DictationRadar

@Suite struct SherpaRecognizerTests {
    @Test func distinguishesVerifiedPackagesAndRejectsMixedOrPartialModels() throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let tokenizer = root.appendingPathComponent("tokenizer")
        try manager.createDirectory(at: tokenizer, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: root) }
        func add(_ file: String) throws {
            try Data([1]).write(to: root.appendingPathComponent(file))
        }
        for file in ["conv_frontend.onnx", "encoder.int8.onnx", "decoder.int8.onnx",
                     "tokenizer/merges.txt", "tokenizer/vocab.json"] { try add(file) }
        #expect(throws: (any Error).self) { try SherpaRecognizer.Layout(at: root) }
        try add("tokenizer/tokenizer_config.json")
        #expect(try SherpaRecognizer.Layout(at: root) == .rumble)
        try add(".DS_Store")
        try add("tokenizer/.DS_Store")
        #expect(try SherpaRecognizer.Layout(at: root) == .rumble)
        let metadata = tokenizer.appendingPathComponent(".DS_Store")
        try manager.removeItem(at: metadata)
        try manager.createSymbolicLink(at: metadata, withDestinationURL: root.appendingPathComponent(".DS_Store"))
        #expect(throws: (any Error).self) { try SherpaRecognizer.Layout(at: root) }
        try manager.removeItem(at: metadata)
        try add("tokens.txt")
        #expect(throws: (any Error).self) { try SherpaRecognizer.Layout(at: root) }
    }

    @Test func recognizesFlatZipformerPackage() throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try manager.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: root) }
        for file in ["encoder-epoch-99-avg-1.onnx", "decoder-epoch-99-avg-1.onnx",
                     "joiner-epoch-99-avg-1.onnx", "tokens.txt"] {
            try Data([1]).write(to: root.appendingPathComponent(file))
        }
        #expect(try SherpaRecognizer.Layout(at: root) == .speedASR)
        try manager.createDirectory(at: root.appendingPathComponent(".DS_Store"), withIntermediateDirectories: false)
        #expect(throws: (any Error).self) { try SherpaRecognizer.Layout(at: root) }
    }

    @Test func offlineTransducerRequiresExactPackageAndPreservesLiteralMarkers() throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try manager.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: root) }
        for file in ["encoder.onnx", "decoder.onnx", "joiner.onnx"] {
            try Data([1]).write(to: root.appendingPathComponent(file))
        }
        #expect(throws: (any Error).self) { try SherpaRecognizer.Layout(at: root) }
        try Data([1]).write(to: root.appendingPathComponent("tokens.txt"))
        let layout = try SherpaRecognizer.Layout(at: root)
        #expect(layout == .transducer)
        #expect(layout.transcript("  save <cap> <file>  ") == "save <cap> <file>")
        #expect(SherpaRecognizer.Layout.speedASR.transcript("save<cap>") == "Save")
        try Data([1]).write(to: root.appendingPathComponent("decoder-epoch-99-avg-1.onnx"))
        #expect(throws: (any Error).self) { try SherpaRecognizer.Layout(at: root) }
    }

    @Test func languagePromptsUseCheckpointNames() {
        let names = Dictionary(uniqueKeysWithValues: SherpaRecognizer.rumbleLanguages)
        #expect(names.count == 30)
        #expect(names["en"] == "English")
        #expect(names["es"] == "Spanish")
        #expect(names["yue"] == "Cantonese")
        #expect(names["fil"] == "Filipino")
    }

    @Test func onlyRumbleRejectsResultsThatExhaustItsTokenBudget() throws {
        let limit = CWRumbleMaxNewTokens
        try SherpaRecognizer.Layout.rumble.validateTokenCount(limit - 1)
        try SherpaRecognizer.Layout.speedASR.validateTokenCount(limit)
        try SherpaRecognizer.Layout.transducer.validateTokenCount(limit)
        for count in [limit, limit + 1] {
            do {
                try SherpaRecognizer.Layout.rumble.validateTokenCount(count)
                Issue.record("Rumble returned an unconfirmed prefix")
            } catch TranscribeError.outputTruncated(_, nil) {
                // The host retries the whole window, so no partial text can escape.
            }
        }
    }

    @Test func punctuationAndCasingFollowTheWord() {
        #expect(SherpaRecognizer.normalize("move<cap> the search bar above the results<.>") ==
                "Move the search bar above the results.")
        #expect(SherpaRecognizer.normalize("and<cap> so<,> my fellow americans<cap><.>") ==
                "And so, my fellow Americans.")
        #expect(SherpaRecognizer.normalize("is <cap> this the api <upp> <?>") == "Is this the API?")
    }

    @Test func emptyOrSpecialTokensDoNotBecomeDictation() {
        #expect(SherpaRecognizer.normalize("") == "")
        #expect(SherpaRecognizer.normalize(" <sos/eos> <blk> <unk> <cap> <upp> <.> ") == "")
        #expect(SherpaRecognizer.normalize("  it's<cap>\nready<unk><!>  ") == "It's ready!")
    }

    @Test func silentAudioIsSkippedAndShortSpeechIsPadded() throws {
        #expect(try SherpaRecognizer.prepare([]).isEmpty)
        #expect(try SherpaRecognizer.prepare(Array(repeating: 0, count: 4_000)).isEmpty)
        #expect(throws: (any Error).self) { try SherpaRecognizer.prepare([.nan]) }
        let short = try SherpaRecognizer.prepare([0, -0.1, 0.2])
        #expect(short.count == 16_000)
        #expect(short.prefix(3).elementsEqual([0, -0.1, 0.2]))
        #expect(short.dropFirst(3).allSatisfy { $0 == 0 })
        let full = Array(repeating: Float(0.04), count: 16_001)
        #expect(try SherpaRecognizer.prepare(full) == full)
    }

    @Test func missingFilesAreReportedBeforeLoadingNativeCode() {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
        do {
            _ = try SherpaRecognizer(path: path)
            Issue.record("A missing SpeedASR package should not load")
        } catch {
            #expect(error.localizedDescription.contains("missing model files"))
        }
    }
}
