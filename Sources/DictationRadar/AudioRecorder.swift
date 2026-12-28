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
    /// The chosen microphone being recorded, or nil for the system's default. Main thread only.
    private var recording: (uid: String?, restarts: [Date])?
    private var observers: [NSObjectProtocol] = []
    /// Called on the main thread when the microphone went away during a
    /// recording. `stop()` still returns what was heard until then.
    var onLost: (@MainActor () -> Void)?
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
        observeDevices()
        if let uid, let device = Microphones.deviceID(uid: uid), (try? start(on: device)) != nil {
            recording = (uid, [])
            return true
        }
        try start(on: nil)
        recording = (nil, [])
        return uid == nil
    }

    /// An engine stops itself when its device goes away or changes its format,
    /// as a Bluetooth headset does when its microphone turns on.
    private func observeDevices() {
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: .AVAudioEngineConfigurationChange, object: nil, queue: nil) { [weak self] _ in
            // The engine waits for this block, and must not be replaced until it returns.
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.engineChanged() } }
        })
        observers.append(center.addObserver(forName: AVCaptureDevice.wasDisconnectedNotification, object: nil, queue: .main) { [weak self] note in
            let gone = (note.object as? AVCaptureDevice)?.uniqueID
            MainActor.assumeIsolated {
                guard let self, let uid = self.recording?.uid, uid == gone else { return }
                self.lost()
            }
        })
    }

    deinit { observers.forEach(NotificationCenter.default.removeObserver) }

    /// Go on with the same microphone when it still works. The default input
    /// may be another device by now, which is what the user would expect.
    /// A device can need a moment, so try again before giving up.
    @MainActor private func engineChanged() {
        guard var current = recording, !engine.isRunning else { return }
        current.restarts = current.restarts.filter { $0.timeIntervalSinceNow > -10 }
        guard current.restarts.count < 6 else { return lost() }
        current.restarts.append(Date())
        recording = current
        engine.inputNode.removeTap(onBus: 0)
        engine = AVAudioEngine()
        engineDevice = nil
        do {
            let device = current.uid.flatMap(Microphones.deviceID(uid:))
            if current.uid != nil, device == nil { throw Self.unavailable }
            try start(on: device)
        } catch {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
                MainActor.assumeIsolated { self?.engineChanged() }
            }
        }
    }

    private static let unavailable = NSError(domain: "AudioRecorder", code: 2,
                                             userInfo: [NSLocalizedDescriptionKey: "The microphone can't be used."])

    @MainActor private func lost() {
        guard recording != nil else { return }
        recording = nil
        onLost?()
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
                    throw Self.unavailable
                }
                engineDevice = device
            }
        }
        let input = engine.inputNode
        // The device's own format. The node's output format can still be the one
        // of the previous device, and a tap with the wrong format crashes the app.
        let inputFormat = input.inputFormat(forBus: 0)
        guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0 else {
            throw NSError(domain: "AudioRecorder", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "No microphone input is available."])
        }
        guard let mono = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: inputFormat.sampleRate,
                                       channels: 1, interleaved: false),
              let converter = AVAudioConverter(from: mono, to: targetFormat) else { throw Self.unavailable }

        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: inputFormat) { [weak self] buffer, _ in
            self?.append(buffer, converter: converter)
        }
        engine.prepare()
        try engine.start()
    }

    /// Stop capture and return everything recorded since `start()`.
    func stop() -> [Float] {
        recording = nil
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        return lock.withLock {
            let out = samples
            samples.removeAll()
            return out
        }
    }

    /// AVAudioConverter would drop or silence the extra channels.
    private static func mono(_ buffer: AVAudioPCMBuffer, format: AVAudioFormat) -> AVAudioPCMBuffer? {
        guard let data = buffer.floatChannelData else { return nil }
        let frames = Int(buffer.frameLength), stride = buffer.stride
        let mixed = MonoMix.mix((0..<Int(buffer.format.channelCount)).map { channel in
            (0..<frames).map { data[channel][$0 * stride] }
        })
        guard let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: max(1, buffer.frameLength)),
              let target = out.floatChannelData?[0] else { return nil }
        out.frameLength = buffer.frameLength
        for (i, sample) in mixed.enumerated() { target[i] = sample }
        return out
    }

    private func append(_ buffer: AVAudioPCMBuffer, converter: AVAudioConverter) {
        guard let buffer = Self.mono(buffer, format: converter.inputFormat) else { return }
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
