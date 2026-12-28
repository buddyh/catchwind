import DictationCore
import Foundation

/// The native engine may reject a GGUF even when its header looks fine. Run a real transcription
/// in a fresh process so a failed load doesn't disturb the menu app or its live engine.
enum ModelProbe {
    static func check(_ file: URL) throws -> [String] {
        guard let executable = Bundle.main.executableURL else { throw ModelImportError.failedProbe }
        let job = Process()
        job.executableURL = executable
        job.arguments = ["--probe-model", file.path]
        let result = Pipe()
        job.standardOutput = result
        job.standardError = FileHandle.nullDevice
        job.standardInput = FileHandle.nullDevice
        let finished = DispatchSemaphore(value: 0)
        job.terminationHandler = { _ in finished.signal() }
        try job.run()
        if finished.wait(timeout: .now() + 120) == .timedOut {
            if job.isRunning { job.terminate() }
            throw ModelImportError.timedOut
        }
        guard job.terminationReason == .exit else { throw ModelImportError.failedProbe }
        if job.terminationStatus == 3 { throw ModelImportError.emptyResult }
        guard job.terminationStatus == 0,
              let data = try result.fileHandleForReading.readToEnd(),
              let languages = try? JSONDecoder().decode([String].self, from: data) else {
            throw ModelImportError.failedProbe
        }
        return languages
    }

    /// No live settings, permissions, microphones, user recordings or network requests.
    static func run(_ path: String) async -> Int32 {
        guard let clip = ABTester.clipURLs()?.long else { return 2 }
        let engine = TranscriptionEngine()
        defer { engine.unload() }
        do {
            try await engine.load(path: path)
            let text = try await engine.transcribe(SelfTest.loadWav16kMono(clip))
            guard text.contains(where: { $0.isLetter || $0.isNumber }) else { return 3 }
            let data = try JSONEncoder().encode(engine.languages)
            guard data.count <= 4096 else { return 1 }
            FileHandle.standardOutput.write(data)
            return 0
        } catch {
            return 1
        }
    }
}
