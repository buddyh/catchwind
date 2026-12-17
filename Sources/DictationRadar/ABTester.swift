import DictationCore
import Foundation

/// Times the active model and a candidate on the same bundled clips, one
/// after the other, on this Mac. Each model gets its own engine instance;
/// model load is excluded, then 1 warm-up and 5 timed runs per clip.
enum ABTester {
    static let warmups = 1
    static let runs = 5

    struct Result {
        var active: ClipTimings
        var candidate: ClipTimings
        var verdict: ABTiming.Verdict
    }

    static func clipURLs() -> (short: URL, long: URL)? {
        if let s = Bundle.main.url(forResource: "jfk-3s", withExtension: "wav", subdirectory: "clips"),
           let l = Bundle.main.url(forResource: "jfk-11s", withExtension: "wav", subdirectory: "clips") {
            return (s, l)
        }
        let repo = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("Resources/clips")
        let s = repo.appendingPathComponent("jfk-3s.wav"), l = repo.appendingPathComponent("jfk-11s.wav")
        return FileManager.default.fileExists(atPath: s.path) ? (s, l) : nil
    }

    static func run(activePath: String, candidatePath: String) async throws -> Result {
        guard let clips = clipURLs() else {
            throw NSError(domain: "ABTester", code: 1, userInfo: [NSLocalizedDescriptionKey: "Test clips are missing."])
        }
        let short = try SelfTest.loadWav16kMono(clips.short)
        let long = try SelfTest.loadWav16kMono(clips.long)
        let active = try await time(modelPath: activePath, short: short, long: long)
        let candidate = try await time(modelPath: candidatePath, short: short, long: long)
        return Result(active: active, candidate: candidate, verdict: ABTiming.verdict(active: active, candidate: candidate))
    }

    private static func time(modelPath: String, short: [Float], long: [Float]) async throws -> ClipTimings {
        let engine = TranscriptionEngine()
        try await engine.load(path: modelPath)
        func measure(_ pcm: [Float]) async throws -> [Double] {
            for _ in 0..<warmups { _ = try await engine.transcribe(pcm) }
            var out: [Double] = []
            for _ in 0..<runs {
                let start = ContinuousClock.now
                _ = try await engine.transcribe(pcm)
                out.append((ContinuousClock.now - start) / .milliseconds(1))
            }
            return out
        }
        return ClipTimings(shortClip: try await measure(short), longClip: try await measure(long))
    }
}
