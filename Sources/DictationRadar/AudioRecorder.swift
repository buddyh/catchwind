import AVFoundation
import DictationCore

/// Captures a microphone and converts it to 16 kHz mono Float32,
/// the input format every transcribe.cpp model expects.
final class AudioRecorder: @unchecked Sendable {
    private var engine = AVAudioEngine()
    /// The device `engine` was set to. Nil follows the system's default input.
    private var engineDevice: AudioDeviceID?
    private let lock = NSLock()
    private var samples: [Float] = []
    private var converter: AVAudioConverter?
    /// Called on the audio thread with the RMS loudness of each new block.
    var onLevel: (@Sendable (Float) -> Void)?
    private let targetFormat = AVAudioFormat(
        commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false
    )!

    /// Record from the microphone with this UID, or from the system's default
    /// input when it is nil, not connected or can't be used. Returns false when
    /// the default stood in for the chosen one.
    @discardableResult
    func start(microphone uid: String? = nil) throws -> Bool {
        lock.withLock { samples.removeAll(keepingCapacity: true) }
        guard let uid else {
            try start(on: nil)
            return true
        }
        if let device = Microphones.deviceID(uid: uid), (try? start(on: device)) != nil { return true }
        try start(on: nil)
        return false
    }

    private func start(on device: AudioDeviceID?) throws {
        if device != engineDevice {
            // An engine keeps the format of its first device, so use a new one.
            engine = AVAudioEngine()
            engineDevice = nil
            if var id = device {
                guard let unit = engine.inputNode.audioUnit,
                      AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
                                           &id, UInt32(MemoryLayout<AudioDeviceID>.size)) == noErr else {
                    engine = AVAudioEngine()
                    throw NSError(domain: "AudioRecorder", code: 2,
                                  userInfo: [NSLocalizedDescriptionKey: "The microphone can't be used."])
                }
                engineDevice = device
            }
        }
        let input = engine.inputNode
        let inputFormat = input.outputFormat(forBus: 0)
        guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0 else {
            throw NSError(domain: "AudioRecorder", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "No microphone input is available."])
        }
        converter = AVAudioConverter(from: inputFormat, to: targetFormat)

        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: inputFormat) { [weak self] buffer, _ in
            self?.append(buffer)
        }
        engine.prepare()
        try engine.start()
    }

    /// Stop capture and return everything recorded since `start()`.
    func stop() -> [Float] {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        return lock.withLock {
            let out = samples
            samples.removeAll()
            return out
        }
    }

    private func append(_ buffer: AVAudioPCMBuffer) {
        guard let converter else { return }
        let ratio = targetFormat.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 32
        guard let out = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: capacity) else { return }

        var consumed = false
        var error: NSError?
        converter.convert(to: out, error: &error) { _, status in
            if consumed {
                status.pointee = .noDataNow
                return nil
            }
            consumed = true
            status.pointee = .haveData
            return buffer
        }
        guard error == nil, let channel = out.floatChannelData?[0] else { return }
        let chunk = UnsafeBufferPointer(start: channel, count: Int(out.frameLength))
        lock.withLock { samples.append(contentsOf: chunk) }
        onLevel?(LevelMeter.rms(chunk))
    }
}
