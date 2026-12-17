import AVFoundation
import Foundation

/// `DictationRadar --selftest <model.gguf> <clip.wav> [runs]` loads a model,
/// transcribes the clip several times and prints the text and median latency.
/// It exercises the same engine path the app uses, without the GUI.
enum SelfTest {
    static func run(arguments: [String]) async -> Int32 {
        guard arguments.count >= 2 else {
            print("usage: DictationRadar --selftest <model.gguf> <clip.wav> [runs]")
            return 2
        }
        let runs = arguments.count > 2 ? max(1, Int(arguments[2]) ?? 5) : 5
        do {
            let pcm = try loadWav16kMono(URL(fileURLWithPath: arguments[1]))
            let engine = TranscriptionEngine()
            let loadStart = ContinuousClock.now
            try await engine.load(path: arguments[0])
            let loadMs = (ContinuousClock.now - loadStart) / .milliseconds(1)
            _ = try await engine.transcribe(pcm) // warm-up
            var times: [Double] = []
            var text = ""
            for _ in 0..<runs {
                let start = ContinuousClock.now
                text = try await engine.transcribe(pcm)
                times.append((ContinuousClock.now - start) / .milliseconds(1))
            }
            times.sort()
            print("text: \(text)")
            print(String(format: "load_ms=%.0f median_ms=%.1f runs=%d audio_s=%.2f", loadMs, times[times.count / 2], runs, Double(pcm.count) / 16_000))
            return 0
        } catch {
            print("selftest failed: \(error)")
            return 1
        }
    }

    static func loadWav16kMono(_ url: URL) throws -> [Float] {
        let file = try AVAudioFile(forReading: url)
        let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false)!
        let input = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
        try file.read(into: input)
        if file.processingFormat == target, let ch = input.floatChannelData?[0] {
            return Array(UnsafeBufferPointer(start: ch, count: Int(input.frameLength)))
        }
        let converter = AVAudioConverter(from: file.processingFormat, to: target)!
        let ratio = 16_000 / file.processingFormat.sampleRate
        let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: AVAudioFrameCount(Double(input.frameLength) * ratio) + 64)!
        var done = false
        var err: NSError?
        converter.convert(to: out, error: &err) { _, status in
            if done { status.pointee = .endOfStream; return nil }
            done = true
            status.pointee = .haveData
            return input
        }
        if let err { throw err }
        return Array(UnsafeBufferPointer(start: out.floatChannelData![0], count: Int(out.frameLength)))
    }
}
