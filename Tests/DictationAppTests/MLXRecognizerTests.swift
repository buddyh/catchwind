import DictationCore
import Foundation
import Testing
@testable import DictationRadar

@Suite struct MLXRecognizerTests {
    private func response(_ data: [UInt8]) throws -> String {
        let pipe = Pipe()
        try pipe.fileHandleForWriting.write(contentsOf: Data(data))
        try pipe.fileHandleForWriting.close()
        return try MLXWorker.receive(fd: pipe.fileHandleForReading.fileDescriptor, until: .now() + 1)
    }

    @Test func acceptsUTF8AndSilence() throws {
        #expect(try response([0, 0, 0, 0]) == "")
        #expect(try response([2, 0, 0, 0, 0xC3, 0xA9]) == "é")
    }

    @Test func rejectsTruncationInvalidUTF8AndOversizedReplies() throws {
        for data: [UInt8] in [[1], [2, 0, 0, 0, 1], [1, 0, 0, 0, 0xFF], [255, 255, 255, 255]] {
            #expect(throws: MLXWorker.Failure.connection) { try response(data) }
        }
    }

    @Test func noReplyCannotStallDictation() throws {
        let pipe = Pipe()
        defer { try? pipe.fileHandleForWriting.close() }
        #expect(throws: MLXWorker.Failure.timeout) {
            try MLXWorker.receive(fd: pipe.fileHandleForReading.fileDescriptor, until: .now() + .milliseconds(20))
        }
    }

    @Test func onlyNewCatalogPackagesReceivePinsFromHost() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let catalog = try RuntimeCatalog.decode(Data(contentsOf: root.appendingPathComponent("data/runtime-catalog.json")))
        var model = try #require(catalog.model(id: "qwen3-asr-0.6b"))
        let original = "/tmp/" + model.file
        #expect(try MLXRecognizer.helperArguments(path: original, file: model, bundled: catalog) == [original])
        let path = "/tmp/another.mlx"
        #expect(throws: MLXWorker.Failure.unavailable) {
            try MLXRecognizer.helperArguments(path: path, file: model, bundled: catalog)
        }
        #expect(throws: MLXWorker.Failure.unavailable) {
            try MLXRecognizer.helperArguments(path: path, file: nil, bundled: catalog)
        }
        model.file = "another.mlx"
        let arguments = try MLXRecognizer.helperArguments(path: path, file: model, bundled: catalog)
        try #require(arguments.count == 2)
        #expect(arguments[0] == path)
        let pins = try #require(Data(base64Encoded: arguments[1]))
        #expect(try JSONDecoder().decode(CatalogModel.self, from: pins) == model)
    }

    @Test func onlyAdvertiseLanguagesSupportedByTheSelectedCheckpoint() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let catalog = try RuntimeCatalog.decode(Data(contentsOf: root.appendingPathComponent("data/runtime-catalog.json")))
        let qwen = try #require(catalog.model(id: "qwen3-asr-0.6b"))
        let aispeech = try #require(catalog.model(id: "aispeech-asr-1206"))
        #expect(MLXRecognizer.languages(for: aispeech) == ["en"])
        #expect(MLXRecognizer.languages(for: qwen) == MLXRecognizer.supportedLanguages)
        #expect(MLXRecognizer.languages(for: nil) == ["en"])
        #expect(catalog.model(id: "phonon-2.5")?.detectsLanguage == true)
        #expect(catalog.model(id: "phonon-2.5-english")?.detectsLanguage == false)
        #expect(!qwen.detectsLanguage)
        #expect(!aispeech.canRun(ggufVersion: "9.0.0", macOSMajor: 13))
        #expect(!aispeech.canRun(ggufVersion: "0.1.0", macOSMajor: 14, physicalMemory: 8 << 30))
        let available = SpeechBackend.mlxHelper != nil
        #expect(qwen.canRun(ggufVersion: "0.1.0", macOSMajor: 14, physicalMemory: 8 << 30) == available)
        #expect(aispeech.canRun(ggufVersion: "0.1.0", macOSMajor: 14, physicalMemory: 16 << 30) == available)
    }
}
