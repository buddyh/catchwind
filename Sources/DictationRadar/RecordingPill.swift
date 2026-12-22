import AppKit
import Observation
import SwiftUI
import DictationCore

/// Live bar heights for the listening pill, fed from the microphone.
@MainActor
@Observable
final class PillLevels {
    private(set) var heights: [Double] = Array(repeating: 0, count: 7)
    private var meter = LevelMeter(count: 7)



    func push(rms: Float) {
        meter.push(rms: rms)
        heights = meter.heights
    }

    func reset() {
        meter.reset()
        heights = meter.heights
    }
}

/// A small floating capsule near the bottom of the screen. It never takes
/// focus and ignores the mouse, so the app you are dictating into stays active.
@MainActor
final class RecordingPill {
    enum Mode {
        /// `onDefaultMicrophone`: the chosen microphone isn't available.
        case listening(onDefaultMicrophone: Bool), transcribing
        /// Recording with no key held. `stopKey` is the shortcut that stops it.
        case handsFree(stopKey: String, onDefaultMicrophone: Bool = false)
    }

    private let panel: NSPanel
    private let background = NSVisualEffectView()
    private let hosting: NSHostingView<PillView>
    private var hideTask: Task<Void, Never>?
    private let levels = PillLevels()

    init() {
        panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 150, height: 36),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]

        background.material = .hudWindow
        background.state = .active
        background.blendingMode = .behindWindow
        background.wantsLayer = true
        background.layer?.masksToBounds = true
        background.autoresizingMask = [.width, .height]

        hosting = NSHostingView(rootView: PillView(content: nil, levels: levels))
        hosting.autoresizingMask = [.width, .height]
        background.addSubview(hosting)
        panel.contentView = background
    }

    /// Feed the loudness of the latest block of audio to the level bars.
    /// Readings that arrive after listening ended are dropped.
    func setLevel(rms: Float) {
        guard isListening else { return }
        levels.push(rms: rms)
    }

    private var isListening = false

    func show(_ mode: Mode) {
        hideTask?.cancel()
        switch mode {
        case let .listening(onDefaultMicrophone):
            levels.reset()
            present(.listening(onDefaultMicrophone: onDefaultMicrophone))
        case .transcribing: present(.transcribing)
        case let .handsFree(stopKey, onDefaultMicrophone):
            present(.handsFree(stopKey: stopKey, onDefaultMicrophone: onDefaultMicrophone))
        }
    }

    /// Show a short message, then hide.
    func flash(_ message: String, seconds: Double = 2.5) {
        present(.message(message))
        hideTask?.cancel()
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            self?.hide()
        }
    }

    func hide() {
        hideTask?.cancel()
        panel.orderOut(nil)
        isListening = false
        // Drop the content so the animations stop while the pill is hidden.
        hosting.rootView = PillView(content: nil, levels: levels)
    }

    private func present(_ content: PillView.Content) {
        switch content {
        case .listening, .handsFree: isListening = true
        case .transcribing, .message: isListening = false
        }
        hosting.rootView = PillView(content: content, levels: levels)
        let size = hosting.fittingSize
        panel.setContentSize(size)
        hosting.frame = NSRect(origin: .zero, size: size)
        background.layer?.cornerRadius = min(size.height / 2, 18)
        position()
        panel.orderFrontRegardless()
    }

    private func position() {
        guard let screen = NSScreen.main else { return }
        let visible = screen.visibleFrame
        let size = panel.frame.size
        panel.setFrameOrigin(NSPoint(x: visible.midX - size.width / 2, y: visible.minY + 24))
    }
}

struct PillView: View {
    enum Content: Equatable {
        case listening(onDefaultMicrophone: Bool = false), transcribing
        case handsFree(stopKey: String, onDefaultMicrophone: Bool = false)
        case message(String)
    }

    /// What the pill shows. Nil while hidden.
    let content: Content?
    /// Live microphone levels for the listening bars.
    var levels: PillLevels? = nil

    var body: some View {
        Group {
            switch content {
            case let .listening(onDefaultMicrophone):
                HStack(spacing: 10) {
                    RecordingDot()
                    LevelBars(levels: levels)
                    Text(onDefaultMicrophone ? "Listening with the default microphone" : "Listening")
                }
            case let .handsFree(stopKey, onDefaultMicrophone):
                HStack(spacing: 10) {
                    RecordingDot()
                    LevelBars(levels: levels)
                    Text(onDefaultMicrophone ? "Hands-free with the default microphone" : "Hands-free")
                    HStack(spacing: 5) {
                        Keycap(label: stopKey, fontSize: 11)
                        Text("stops")
                        Keycap(label: "esc", fontSize: 11)
                            .padding(.leading, 5)
                        Text("cancels")
                    }
                    .foregroundStyle(.secondary)
                }
                .fixedSize()
            case .transcribing:
                HStack(spacing: 10) {
                    PillSpinner()
                    Text("Transcribing")
                }
            case let .message(text):
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "info.circle.fill")
                        .foregroundStyle(.secondary)
                    Text(text)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: 380, alignment: .leading)
                .fixedSize()
            case nil:
                EmptyView()
            }
        }
        .font(.system(size: 13, weight: .medium))
        .foregroundStyle(.primary)
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
        .frame(minHeight: 36)
    }
}

/// A red recording dot with a slow halo.
private struct RecordingDot: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if reduceMotion {
            dot(halo: 0.5)
        } else {
            TimelineView(.animation(minimumInterval: 1 / 30)) { context in
                let t = context.date.timeIntervalSinceReferenceDate
                dot(halo: 0.5 + 0.5 * sin(t * 2 * .pi / 1.6))
            }
        }
    }

    private func dot(halo: Double) -> some View {
        Circle()
            .fill(Color.red)
            .frame(width: 8, height: 8)
            .background {
                Circle()
                    .fill(Color.red.opacity(0.28 * (1 - halo)))
                    .frame(width: 8 + 8 * halo, height: 8 + 8 * halo)
            }
            .frame(width: 16, height: 16)
    }
}

/// A level meter that follows your voice: the newest reading is on the
/// right and older ones scroll left. Without live levels (the Settings
/// snapshots), it shows a fixed resting shape.
private struct LevelBars: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var levels: PillLevels?
    private static let count = 7
    private static let restingHeights: [Double] = [0.35, 0.6, 0.85, 1, 0.75, 0.5, 0.3]

    var body: some View {
        // The tap delivers about 10 readings a second; ease between them so
        // the bars glide. With Reduce Motion, jump straight to each reading.
        bars(levels?.heights ?? Self.restingHeights)
            .animation(reduceMotion ? nil : .linear(duration: 0.1), value: levels?.heights ?? [])
    }

    private func bars(_ heights: [Double]) -> some View {
        HStack(alignment: .center, spacing: 2.5) {
            ForEach(0..<Self.count, id: \.self) { i in
                Capsule()
                    .fill(Color.primary.opacity(0.75))
                    .frame(width: 2.5, height: max(3, 3 + 13 * heights[i]))
            }
        }
        .frame(height: 16)
        .accessibilityHidden(true)
    }
}

/// A calm open-ring spinner.
private struct PillSpinner: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if reduceMotion {
            Image(systemName: "ellipsis")
                .frame(width: 14, height: 14)
        } else {
            TimelineView(.animation) { context in
                let t = context.date.timeIntervalSinceReferenceDate
                ring.rotationEffect(.degrees((t / 0.9).truncatingRemainder(dividingBy: 1) * 360))
            }
        }
    }

    private var ring: some View {
        ZStack {
            Circle().stroke(Color.primary.opacity(0.15), lineWidth: 2)
            Circle()
                .trim(from: 0, to: 0.3)
                .stroke(Color.primary.opacity(0.85), style: StrokeStyle(lineWidth: 2, lineCap: .round))
        }
        .frame(width: 14, height: 14)
    }
}
