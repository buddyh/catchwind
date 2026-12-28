import AVFoundation
import Testing
import TranscribeCpp
@testable import DictationRadar

private actor FileUpdates {
    private(set) var values: [MediaTranscriber.Update] = []
    func record(_ value: MediaTranscriber.Update) { values.append(value) }
}

@Suite struct MediaTranscriberTests {
    @Test func cantoneseDictationDoesNotAddSpacesBetweenWindows() throws {
        let audio = Array(repeating: Float(0.25), count: SpeechWindow.rate * 32)
        var segments = 0
        let result = try TranscriptionEngine.recognize(audio, limitMs: 30_000, language: "yue") { _ in
            segments += 1
            return segments == 1 ? "廣東" : "話"
        }
        #expect(segments == 2)
        #expect(result == "廣東話")
    }

    @Test func liveDictationKeepsEverySampleWhenSessionLimitIsOptimistic() throws {
        let input = (0..<(SpeechWindow.rate * 8)).map { Float($0) / 200_000 }
        var accepted: [Float] = []
        var sections = 0
        let output = try TranscriptionEngine.recognize(input, limitMs: 6_000, language: "en") { pcm in
            if pcm.count > 3 * SpeechWindow.rate { throw TranscribeError.inputTooLong("small context") }
            accepted += pcm
            sections += 1
            return " word "
        }
        #expect(accepted.elementsEqual(input))
        #expect(sections >= 3)
        #expect(output == Array(repeating: "word", count: sections).joined(separator: " "))
    }

    @Test func retryDenseSpeechOnlyUntilOneSecond() throws {
        let input = (0..<(SpeechWindow.rate * 5)).map { Float($0) / 100_000 }
        var accepted: [Float] = []
        var retries = 0
        var words: [String] = []
        let output = try TranscriptionEngine.recognize(input, limitMs: 0, language: "en") { pcm in
            if pcm.count > SpeechWindow.rate {
                retries += 1
                throw TranscribeError.outputTruncated(message: "dense speech", partial: nil)
            }
            accepted += pcm
            words.append(String(words.count))
            return words.last ?? ""
        }
        #expect(accepted.elementsEqual(input))
        #expect(retries > 1)
        #expect(output == words.joined(separator: " "))
        var attempts = 0
        #expect(throws: TranscribeError.self) {
            _ = try TranscriptionEngine.recognize(Array(input.prefix(SpeechWindow.rate)), limitMs: 0, language: nil) { _ in
                attempts += 1
                throw TranscribeError.outputTruncated(message: "still truncated", partial: nil)
            }
        }
        #expect(attempts == 1)
    }

    @Test func ordinaryDictationUsesOneRun() throws {
        let audio = [Float](repeating: 0.5, count: SpeechWindow.rate)
        let output = try TranscriptionEngine.recognize(audio, limitMs: 0, language: nil) { pcm in
            #expect(pcm == audio)
            return "No need to split this."
        }
        #expect(output == "No need to split this.")
    }

    @Test func splitsInAPauseAndPreservesEverySample() throws {
        let rate = SpeechWindow.rate
        var pcm = [Float](repeating: 0.25, count: 2 * SpeechWindow.limit + 881)
        let pause = 21 * rate
        for i in pause..<(pause + rate / 5) { pcm[i] = 0 }
        var window = SpeechWindow()
        for i in stride(from: 0, to: pcm.count, by: 769) {
            window.append(Array(pcm[i..<min(i + 769, pcm.count)]))
        }
        let value = window.take(final: false)
        let first = try #require(value)
        #expect(first.count == pause + rate / 10)
        var result = first
        while let chunk = window.take(final: true) {
            #expect(chunk.count <= SpeechWindow.limit + rate)
            result.append(contentsOf: chunk)
        }
        #expect(result.count == pcm.count)
        #expect(result.elementsEqual(pcm))
        #expect(window.take(final: true) == nil)
    }

    @Test(arguments: [250, 11_000, 20_000, 25_500, Int64.max] as [Int64])
    func respectsModelLimitEvenForTheLastWindow(ms: Int64) {
        let samples = [Float](repeating: 0.2, count: 27 * SpeechWindow.rate)
        var window = SpeechWindow(maxAudioMs: ms)
        window.append(samples)
        var total = 0
        while let chunk = window.take(final: true) {
            #expect(!chunk.isEmpty && chunk.count <= Int(min(ms, 26_000)) * 16)
            total += chunk.count
        }
        #expect(total == samples.count)
    }

    @Test func noDanglingSliverAfterTwentyFiveSeconds() {
        var window = SpeechWindow()
        let count = SpeechWindow.limit + 180
        window.append(Array(repeating: 0.2, count: count))
        #expect(window.take(final: false) == nil)
        #expect(window.take(final: true)?.count == count)
    }

    @Test func decodesStereoAt48kAndReportsAudioTime() async throws {
        let url = try wave(seconds: 2, sound: true)
        defer { try? FileManager.default.removeItem(at: url) }
        let updates = FileUpdates()
        try await MediaTranscriber.run(url, recognize: { samples in
            #expect(abs(samples.count - 32_000) < 100)
            return "  Local transcript. \n"
        }, update: { await updates.record($0) })
        let items = await updates.values
        #expect(items.count == 1)
        let item = try #require(items.first)
        #expect(item.start == 0)
        #expect(abs(item.end - 2) < 0.01)
        #expect(item.text == "Local transcript.")
    }

    @Test func timeMarksIncludeAnEmptyEditBeforeTheAudio() async throws {
        let source = try wave(seconds: 2, sound: true)
        let movie = source.deletingPathExtension().appendingPathExtension("mov")
        defer {
            try? FileManager.default.removeItem(at: source)
            try? FileManager.default.removeItem(at: movie)
        }
        let asset = AVURLAsset(url: source)
        let audio = try await asset.loadTracks(withMediaType: .audio)
        let first = try #require(audio.first)
        let composition = AVMutableComposition()
        let track = try #require(composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid))
        let range = try await first.load(.timeRange)
        try track.insertTimeRange(range, of: first, at: CMTime(seconds: 4, preferredTimescale: 600))
        let export = try #require(AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough))
        export.outputFileType = .mov
        export.outputURL = movie
        await export.export()
        let updates = FileUpdates()
        try await MediaTranscriber.run(movie, recognize: { _ in "Hello" }, update: { await updates.record($0) })
        let items = await updates.values
        let item = try #require(items.first)
        #expect(abs(item.start - 4) < 0.01)
        #expect(abs(item.end - 6) < 0.01)
    }

    @Test func silenceDoesNotFeedTheSpeechEngine() async throws {
        let url = try wave(seconds: 1, sound: false)
        defer { try? FileManager.default.removeItem(at: url) }
        await #expect(throws: MediaTranscriber.Failure.silent) {
            try await MediaTranscriber.run(url, recognize: { _ in
                Issue.record("Silent input must not be recognized")
                return ""
            }, update: { _ in })
        }
    }

    @Test func rejectsRemoteMissingAndCorruptInput() async throws {
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).wav")
        func read(_ url: URL) async throws {
            try await MediaTranscriber.run(url, recognize: { _ in "unexpected" }, update: { _ in })
        }
        await #expect(throws: MediaTranscriber.Failure.invalidFile) {
            try await read(URL(string: "https://example.invalid/interview.mp3")!)
        }
        await #expect(throws: MediaTranscriber.Failure.unreadable) { try await read(missing) }
        try Data("not a wave".utf8).write(to: missing)
        defer { try? FileManager.default.removeItem(at: missing) }
        await #expect(throws: (any Error).self) { try await read(missing) }
    }

    @Test func cancellationDiscardsInFlightText() async throws {
        let url = try wave(seconds: 2, sound: true)
        defer { try? FileManager.default.removeItem(at: url) }
        let task = Task {
            try await MediaTranscriber.run(url, recognize: { _ in
                withUnsafeCurrentTask { $0?.cancel() }
                return "Late text"
            }, update: { _ in Issue.record("Published after cancellation") })
        }
        await #expect(throws: CancellationError.self) { try await task.value }
    }

    private func wave(seconds: Int, sound: Bool) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).wav")
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2))
        let n = AVAudioFrameCount(seconds * 48_000)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: n))
        buffer.frameLength = n
        let channels = try #require(buffer.floatChannelData)
        for i in 0..<Int(n) {
            channels[0][i] = sound ? 0.1 * sin(Float(i) * 0.04) : 0
            channels[1][i] = 0
        }
        var settings = format.settings
        settings[AVLinearPCMIsNonInterleaved] = false
        let file = try AVAudioFile(forWriting: url, settings: settings)
        try file.write(from: buffer)
        return url
    }
}
