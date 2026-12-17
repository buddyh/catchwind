import Foundation
import Testing
@testable import DictationCore

@Suite struct VoiceSampleStoreTests {
    func tempStore() -> VoiceSampleStore {
        VoiceSampleStore(directory: FileManager.default.temporaryDirectory
            .appendingPathComponent("voice-\(UUID().uuidString)", isDirectory: true))
    }

    func tone(seconds: Double) -> [Float] {
        (0..<Int(seconds * 16_000)).map { Float(sin(Double($0) * 0.05) * 0.5) }
    }

    @Test func wavRoundTrips() throws {
        let pcm: [Float] = [0, 0.5, -0.5, 1, -1, 0.25]
        let back = try #require(WAV.decode(WAV.encode(pcm, sampleRate: 16_000)))
        #expect(back.count == pcm.count)
        for (a, b) in zip(pcm, back) { #expect(abs(a - b) < 0.0001) }
        #expect(WAV.decode(Data("not a wav".utf8)) == nil)
    }

    @Test func savesPrivatelyAndReplacesPerPrompt() throws {
        let store = tempStore()
        defer { try? store.deleteAll() }
        #expect(store.samples().isEmpty)
        try store.save(prompt: 2, pcm: tone(seconds: 1.5))
        try store.save(prompt: 0, pcm: tone(seconds: 2))
        let again = try store.save(prompt: 2, pcm: tone(seconds: 3))
        let samples = store.samples()
        #expect(samples.map(\.prompt) == [0, 2])
        #expect(samples[1] == again)
        #expect(samples[1].text == VoicePrompts.sentences[2])
        #expect(abs(samples[1].seconds - 3) < 0.001)
        #expect(try store.load(samples[1]).count == 48_000)

        let fm = FileManager.default
        let dirMode = try fm.attributesOfItem(atPath: store.directory.path)[.posixPermissions] as? Int
        let fileMode = try fm.attributesOfItem(atPath: store.url(for: samples[0]).path)[.posixPermissions] as? Int
        let indexMode = try fm.attributesOfItem(atPath: store.directory.appendingPathComponent("samples.json").path)[.posixPermissions] as? Int
        #expect(dirMode == 0o700)
        #expect(fileMode == 0o600)
        #expect(indexMode == 0o600)
    }

    @Test func rejectsShortRecordingsAndUnknownPrompts() {
        let store = tempStore()
        defer { try? store.deleteAll() }
        #expect(throws: VoiceSampleStore.StoreError.tooShort) { try store.save(prompt: 0, pcm: tone(seconds: 0.5)) }
        #expect(throws: VoiceSampleStore.StoreError.badPrompt) { try store.save(prompt: 99, pcm: tone(seconds: 2)) }
        #expect(store.samples().isEmpty)
    }

    @Test func deleteAllRemovesTheFolder() throws {
        let store = tempStore()
        try store.save(prompt: 1, pcm: tone(seconds: 1.2))
        #expect(store.hasFiles)
        try store.deleteAll()
        #expect(!store.hasFiles)
        #expect(!FileManager.default.fileExists(atPath: store.directory.path))
        #expect(store.samples().isEmpty)
        try store.deleteAll() // a second delete is fine
    }

    @Test func skipsEntriesWhoseFileIsGone() throws {
        let store = tempStore()
        defer { try? store.deleteAll() }
        let s = try store.save(prompt: 3, pcm: tone(seconds: 1.2))
        try FileManager.default.removeItem(at: store.url(for: s))
        #expect(store.samples().isEmpty)
    }
}
