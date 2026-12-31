import AVFoundation
import DictationCore
import Foundation

/// `DictationRadar --selftest <model-path> <clip.wav> [runs]` loads a model,
/// transcribes the clip several times and prints the text and median latency.
/// It exercises the same engine path the app uses, without the GUI.
enum SelfTest {
    static func run(arguments: [String]) async -> Int32 {
        guard arguments.count >= 2 else {
            print("usage: DictationRadar --selftest <model-path> <clip.wav> [runs]")
            return 2
        }
        let runs = arguments.count > 2 ? max(1, Int(arguments[2]) ?? 5) : 5
        do {
            let pcm = try loadWav16kMono(URL(fileURLWithPath: arguments[1]))
            let engine = TranscriptionEngine()
            defer { engine.unload() }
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

    /// `DictationRadar --install-model <id> [directory]` downloads, verifies and
    /// installs one catalog model with the same store the app uses.
    static func installModel(arguments: [String]) async -> Int32 {
        guard let id = arguments.first, let catalog = ModelLocator.loadCatalog(), let model = catalog.model(id: id) else {
            print("usage: DictationRadar --install-model <catalog id> [directory]")
            return 2
        }
        let dir = arguments.count > 1 ? URL(fileURLWithPath: arguments[1]) : ModelLocator.modelsDirectory
        let store = ModelStore(directory: dir, downloader: URLSessionDownloader())
        let started = ContinuousClock.now
        do {
            try await store.install(model) { fraction in
                let pct = Int(fraction * 100)
                if pct % 10 == 0 { FileHandle.standardError.write(Data("\r\(pct)%".utf8)) }
            }
            let s = (ContinuousClock.now - started) / .seconds(1)
            print("\ninstalled \(model.id) in \(String(format: "%.0f", s)) s, verified=\(store.isInstalled(model))")
            return 0
        } catch {
            print("\ninstall failed: \(error)")
            return 1
        }
    }

    /// `DictationRadar --radar-check <active model id> [manifest.json]` prints
    /// what the radar would suggest, using demo pacing and saving nothing.
    static func radarCheck(arguments: [String]) -> Int32 {
        guard let active = arguments.first else {
            print("usage: DictationRadar --radar-check <active model id> [manifest.json]")
            return 2
        }
        let path = arguments.count > 1 ? arguments[1]
            : Bundle.main.path(forResource: "radar-v1", ofType: "json") ?? "radar/v1.json"
        guard let data = FileManager.default.contents(atPath: path),
              let manifest = ManifestSource.choose(bundled: data, fetched: nil) else {
            print("no usable manifest at \(path)")
            return 1
        }
        let catalog = ModelLocator.loadCatalog()
        let scored = catalog.map {
            manifest.addingVariants(from: $0, bundled: ModelLocator.loadBundledCatalog())
        } ?? manifest
        let result = RadarScorer.evaluate(manifest: scored, activeRuntimeID: active,
                                          speeds: catalog?.macSpeeds ?? .init())
        var pacer = AlertPacer()
        let shown = pacer.candidateToShow(from: result.upgrades, now: Date(), demo: true)
        print("leaderboard v\(manifest.source.leaderboardVersion), active \(active)")
        for c in result.upgrades {
            print(String(format: "upgrade: %@ (%@) gain=%.2f wins=%d/%d bytes=%lld", c.model.id, c.kindOfModel.lowercased(), c.gain, c.setWins, c.setCount, c.model.bytes))
        }
        for c in result.overSizeLimit {
            print(String(format: "over the size limit: %@ gain=%.2f bytes=%lld", c.model.id, c.gain, c.model.bytes))
        }
        print("waiting on runtime: \(result.waitingOnRuntime.count)")
        print("would show: \(shown?.model.id ?? "nothing")")
        return 0
    }

    /// `DictationRadar --ab-test <active-path> <candidate-path>` runs the same
    /// local check the app runs before offering a switch: timing on the
    /// bundled clips and, when there are recordings, word errors on the
    /// user's voice. `DICTATION_RADAR_VOICE_DIR` points it at another folder.
    static func abTest(arguments: [String]) async -> Int32 {
        guard arguments.count == 2 else {
            print("usage: DictationRadar --ab-test <active-path> <candidate-path>")
            return 2
        }
        do {
            let voiceDir = ProcessInfo.processInfo.environment["DICTATION_RADAR_VOICE_DIR"]
                .map { VoiceSampleStore(directory: URL(fileURLWithPath: $0, isDirectory: true)) }
            let r = try await ABTester.run(activePath: arguments[0], candidatePath: arguments[1],
                                           voice: voiceDir ?? ABTester.voiceStore)
            print(String(format: "short clip median: active %.1f ms, candidate %.1f ms (%+.1f)",
                         r.active.shortMedian, r.candidate.shortMedian, r.verdict.shortDeltaMs))
            print(String(format: "long clip median:  active %.1f ms, candidate %.1f ms (%+.1f)",
                         r.active.longMedian, r.candidate.longMedian, r.verdict.longDeltaMs))
            if let a = r.activeVoice, let c = r.candidateVoice {
                print(String(format: "your voice (%d recordings, %d words): active %.1f%% WER (%d errors), candidate %.1f%% WER (%d errors)",
                             r.voiceSamples.count, a.errors.words, a.errors.percent, a.errors.errors,
                             c.errors.percent, c.errors.errors))
                for (i, sample) in r.voiceSamples.enumerated() {
                    print("  read:      \(sample.text)")
                    print("  active:    \(a.transcripts[i])  [errors: \(a.perSample[i].errors)]")
                    print("  candidate: \(c.transcripts[i])  [errors: \(c.perSample[i].errors)]")
                }
            } else {
                print("your voice: no recordings (the Radar page > Your Voice)")
            }
            print("speed rule: \(r.verdict.speedOK ? "pass" : "fail")")
            print("verdict: \(r.verdict.passes ? "pass" : "fail")")
            return 0
        } catch {
            print("ab-test failed: \(error)")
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
