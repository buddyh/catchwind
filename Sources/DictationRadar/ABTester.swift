import DictationCore
import Foundation

/// Times the active model and a candidate on the same bundled clips, one
/// after the other, on this Mac. Each model gets its own engine instance;
/// model load is excluded, then 1 warm-up and 5 timed runs per clip.
///
/// When the user has recorded voice samples, each model also transcribes
/// every recording once, and its word errors against the sentence that was
/// read are counted. The recordings are read from disk and never leave it.
enum ABTester {
    static let warmups = 1
    static let runs = 5

    /// One model's results on the user's recordings.
    struct VoiceRun {
        var errors: WordErrors
        /// One transcript per recording, in recording order.
        var transcripts: [String]
        /// Word errors per recording, in recording order.
        var perSample: [WordErrors]
        var totalMs: Double
    }

    struct Result {
        var active: ClipTimings
        var candidate: ClipTimings
        var activeVoice: VoiceRun?
        var candidateVoice: VoiceRun?
        var voiceSamples: [VoiceSample]
        var verdict: ABTiming.Verdict
    }

    static var voiceStore: VoiceSampleStore { VoiceSampleStore(directory: ModelLocator.voiceDirectory) }

    static func clipURLs() -> (short: URL, long: URL)? {
        if let s = Bundle.main.url(forResource: "jfk-3s", withExtension: "wav", subdirectory: "clips"),
           let l = Bundle.main.url(forResource: "jfk-11s", withExtension: "wav", subdirectory: "clips") {
            return (s, l)
        }
        let repo = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("Resources/clips")
        let s = repo.appendingPathComponent("jfk-3s.wav"), l = repo.appendingPathComponent("jfk-11s.wav")
        return FileManager.default.fileExists(atPath: s.path) ? (s, l) : nil
    }

    static func run(activePath: String, candidatePath: String, voice: VoiceSampleStore? = voiceStore) async throws -> Result {
        try Task.checkCancellation()
        guard let clips = clipURLs() else {
            throw NSError(domain: "ABTester", code: 1, userInfo: [NSLocalizedDescriptionKey: "Test clips are missing."])
        }
        let short = try SelfTest.loadWav16kMono(clips.short)
        let long = try SelfTest.loadWav16kMono(clips.long)
        // A recording that can't be read is left out rather than failing the whole test.
        var samples: [VoiceSample] = []
        var recordings: [[Float]] = []
        for sample in voice?.samples() ?? [] {
            try Task.checkCancellation()
            guard let pcm = try? voice?.load(sample), !pcm.isEmpty else {
                NSLog("DictationRadar voice test: skipping unreadable %@", sample.file)
                continue
            }
            samples.append(sample)
            recordings.append(pcm)
        }
        let (active, activeVoice) = try await measure(modelPath: activePath, short: short, long: long,
                                                      samples: samples, recordings: recordings)
        let (candidate, candidateVoice) = try await measure(modelPath: candidatePath, short: short, long: long,
                                                            samples: samples, recordings: recordings)
        try Task.checkCancellation()
        let verdict = ABTiming.verdict(active: active, candidate: candidate,
                                       activeVoice: activeVoice?.errors, candidateVoice: candidateVoice?.errors)
        return Result(active: active, candidate: candidate, activeVoice: activeVoice,
                      candidateVoice: candidateVoice, voiceSamples: samples, verdict: verdict)
    }

    private static func measure(modelPath: String, short: [Float], long: [Float],
                                samples: [VoiceSample], recordings: [[Float]]) async throws -> (ClipTimings, VoiceRun?) {
        try Task.checkCancellation()
        let engine = TranscriptionEngine()
        let measurement: (ClipTimings, VoiceRun?)
        do {
            try await engine.load(path: modelPath)
            measurement = try await measureLoaded(engine, short: short, long: long,
                                                  samples: samples, recordings: recordings)
        } catch {
            await engine.unloadAndWait()
            throw error
        }
        await engine.unloadAndWait()
        return measurement
    }

    private static func measureLoaded(_ engine: TranscriptionEngine, short: [Float], long: [Float],
                                      samples: [VoiceSample], recordings: [[Float]]) async throws -> (ClipTimings, VoiceRun?) {
        let timings = try await time(engine: engine, short: short, long: long)
        guard !samples.isEmpty else { return (timings, nil) }
        // The engine is warm from the timing runs, so one pass per recording is enough.
        var run = VoiceRun(errors: .zero, transcripts: [], perSample: [], totalMs: 0)
        for (sample, pcm) in zip(samples, recordings) {
            try Task.checkCancellation()
            let start = ContinuousClock.now
            let text = try await engine.transcribe(pcm)
            run.totalMs += (ContinuousClock.now - start) / .milliseconds(1)
            let errors = WordErrorRate.errors(reference: sample.text, hypothesis: text)
            run.transcripts.append(text)
            run.perSample.append(errors)
            run.errors = run.errors + errors
        }
        return (timings, run)
    }

    private static func time(engine: TranscriptionEngine, short: [Float], long: [Float]) async throws -> ClipTimings {
        func measure(_ pcm: [Float]) async throws -> [Double] {
            for _ in 0..<warmups {
                try Task.checkCancellation()
                _ = try await engine.transcribe(pcm)
            }
            var out: [Double] = []
            for _ in 0..<runs {
                try Task.checkCancellation()
                let start = ContinuousClock.now
                _ = try await engine.transcribe(pcm)
                out.append((ContinuousClock.now - start) / .milliseconds(1))
            }
            return out
        }
        return ClipTimings(shortClip: try await measure(short), longClip: try await measure(long))
    }
}
