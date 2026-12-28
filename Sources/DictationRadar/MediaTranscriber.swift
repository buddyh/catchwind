import AVFoundation
import Foundation
import UniformTypeIdentifiers

/// Decode the first audio track incrementally. Keep at most one speech window and the
/// decoder's current packet in memory, even for an hour-long video.
enum MediaTranscriber {
    static let formats = ["m4a", "aac", "mp3", "wav", "aif", "aiff", "caf", "flac", "mp4", "m4v", "mov"]
    static var types: [UTType] { formats.compactMap { UTType(filenameExtension: $0) } }

    enum Failure: LocalizedError, Equatable {
        case invalidFile, unreadable, noTrack, silent, changedModel
        var errorDescription: String? {
            switch self {
            case .invalidFile: "Choose a local audio or video file, such as M4A, MP3, WAV, MOV or MP4."
            case .unreadable: "Couldn't read the audio. Download the full file or export an unprotected copy as M4A or WAV."
            case .noTrack: "This file doesn't have an audio track. Choose a recording with sound."
            case .silent: "No speech came back. Check the recording, model and language."
            case .changedModel: "The model changed. Choose the file again to use the new model."
            }
        }
    }

    struct Update: Sendable, Equatable {
        let start: Double
        let end: Double
        let duration: Double?
        var text: String
    }

    /// The engine runs one chunk at a time. Live dictations can use its queue between chunks.
    static func run(_ url: URL, maxAudioMs: Int64 = 0, recognize: @Sendable ([Float]) async throws -> String,
                    update: @Sendable (Update) async -> Void) async throws {
        try Task.checkCancellation()
        guard url.isFileURL, formats.contains(url.pathExtension.lowercased()) else { throw Failure.invalidFile }
        guard (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else {
            throw Failure.unreadable
        }
        // A movie can point to other files. Only read the self-contained recording chosen here.
        let asset = AVURLAsset(url: url, options: [
            AVURLAssetReferenceRestrictionsKey: AVAssetReferenceRestrictions.forbidAll.rawValue
        ])
        let track: AVAssetTrack
        let reader: AVAssetReader
        do {
            guard let first = try await asset.loadTracks(withMediaType: .audio).first else { throw Failure.noTrack }
            track = first
            reader = try AVAssetReader(asset: asset)
        } catch let failure as Failure {
            throw failure
        } catch {
            try Task.checkCancellation()
            throw Failure.unreadable
        }
        let range = try? await track.load(.timeRange)
        let duration = range?.end.seconds
        // AVFoundation synthesizes silence for a leading empty edit. Start at
        // the first real packet instead so the first mark points into the video.
        if let range, let segments = try? await track.load(.segments),
           let first = segments.first(where: { !$0.isEmpty })?.timeMapping.target.start,
           first > .zero, first < range.end {
            reader.timeRange = CMTimeRange(start: first, end: range.end)
        }
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: SpeechWindow.rate,
            AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ]
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw Failure.unreadable }
        reader.add(output)
        guard reader.startReading() else { throw Failure.unreadable }
        defer { if reader.status == .reading { reader.cancelReading() } }
        var window = SpeechWindow(maxAudioMs: maxAudioMs)
        let rate = Double(SpeechWindow.rate)
        var cursor = 0.0
        var hasText = false
        while true {
            try Task.checkCancellation()
            let packet = try autoreleasepool { try decode(output) }
            if packet == nil, reader.status != .completed { throw Failure.unreadable }
            // Edited movies can start several seconds into the timeline or skip
            // an interval. Finish the preceding speech before crossing that gap.
            let expected = cursor + Double(window.count) / rate
            let time = packet?.start ?? expected
            let discontinuity = abs(expected - time) > 0.02
            if !discontinuity, let packet { window.append(packet.samples) }
            while let samples = window.take(final: packet == nil || discontinuity) {
                try Task.checkCancellation()
                let text: String
                if samples.contains(where: { abs($0) > 0.0001 }) {
                    text = try await recognize(samples).trimmingCharacters(in: .whitespacesAndNewlines)
                } else {
                    text = ""
                }
                try Task.checkCancellation()
                let start = cursor
                cursor += Double(samples.count) / rate
                hasText = hasText || !text.isEmpty
                await update(Update(start: start, end: cursor,
                                    duration: duration.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }, text: text))
            }
            guard let packet else { break }
            if discontinuity {
                cursor = time
                window.append(packet.samples)
            }
        }
        guard hasText else { throw Failure.silent }
    }

    private struct Packet {
        let start: Double?
        let samples: [Float]
    }

    private static func decode(_ output: AVAssetReaderTrackOutput) throws -> Packet? {
        guard let sample = output.copyNextSampleBuffer() else { return nil }
        let seconds = sample.presentationTimeStamp.seconds
        let start = seconds.isFinite && seconds < Double(Int32.max) ? max(0, seconds) : nil
        if sample.numSamples == 0 { return Packet(start: start, samples: []) }
        guard let block = sample.dataBuffer, let description = sample.formatDescription,
              let format = CMAudioFormatDescriptionGetStreamBasicDescription(description)?.pointee,
              format.mSampleRate == Double(SpeechWindow.rate), format.mChannelsPerFrame == 1,
              format.mBytesPerFrame == 4, format.mFormatFlags & kAudioFormatFlagIsFloat != 0,
              block.dataLength == sample.numSamples * MemoryLayout<Float>.size else {
            throw Failure.unreadable
        }
        var samples = [Float](repeating: 0, count: sample.numSamples)
        let status = samples.withUnsafeMutableBytes { bytes in
            CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: bytes.count, destination: bytes.baseAddress!)
        }
        guard status == noErr, samples.allSatisfy(\.isFinite) else { throw Failure.unreadable }
        return Packet(start: start, samples: samples)
    }
}

/// Use the quietest 200 ms near each boundary. A cut belongs to exactly one window.
struct SpeechWindow {
    static let rate = 16_000
    static let limit = rate * 25
    private var samples: [Float] = []
    var count: Int { samples.count }
    private let capacity: Int

    init(maxAudioMs: Int64 = 0) {
        let ms = maxAudioMs > 0 ? min(maxAudioMs, 26_000) : 26_000
        capacity = Int(ms) * Self.rate / 1_000
    }

    mutating func append(_ packet: [Float]) {
        samples.append(contentsOf: packet)
    }

    mutating func take(final: Bool) -> [Float]? {
        // Keep a second in reserve so a file ending just past the limit doesn't force
        // a tiny final inference. Deliver shorter recordings as a single unit.
        guard samples.count >= capacity else {
            guard final, !samples.isEmpty else { return nil }
            defer { samples = [] }
            return samples
        }
        let target = capacity - min(Self.rate, capacity / 8)
        let span = min(Self.rate / 5, max(1, target / 10))
        var cut = target
        var quietest = Double.infinity
        for end in stride(from: target, through: target * 18 / 25, by: -span) {
            let energy = samples[(end - span)..<end].reduce(0.0) { $0 + Double($1) * Double($1) }
            if energy < quietest {
                quietest = energy
                cut = end - span / 2
                if energy == 0 { break }
            }
        }
        let result = Array(samples.prefix(cut))
        samples.removeFirst(cut)
        return result
    }
}
