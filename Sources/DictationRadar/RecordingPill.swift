import AppKit
import SwiftUI

/// A small floating capsule near the bottom of the screen. It never takes
/// focus and ignores the mouse, so the app you are dictating into stays active.
@MainActor
final class RecordingPill {
    enum Mode { case listening, transcribing }

    private let panel: NSPanel
    private let background = NSVisualEffectView()
    private let hosting: NSHostingView<PillView>
    private var hideTask: Task<Void, Never>?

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

        hosting = NSHostingView(rootView: PillView(content: nil))
        hosting.autoresizingMask = [.width, .height]
        background.addSubview(hosting)
        panel.contentView = background
    }

    func show(_ mode: Mode) {
        hideTask?.cancel()
        present(mode == .listening ? .listening : .transcribing)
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
        // Drop the content so the animations stop while the pill is hidden.
        hosting.rootView = PillView(content: nil)
    }

    private func present(_ content: PillView.Content) {
        hosting.rootView = PillView(content: content)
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
        case listening, transcribing
        case message(String)
    }

    /// What the pill shows. Nil while hidden.
    let content: Content?

    var body: some View {
        Group {
            switch content {
            case .listening:
                HStack(spacing: 10) {
                    RecordingDot()
                    LevelBars()
                    Text("Listening")
                }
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

/// A gentle level meter. The pill has no audio level to show, so the bars
/// move on their own to say "recording now".
private struct LevelBars: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private static let count = 7
    private static let restingHeights: [Double] = [0.35, 0.6, 0.85, 1, 0.75, 0.5, 0.3]

    var body: some View {
        if reduceMotion {
            bars(Self.restingHeights)
        } else {
            TimelineView(.animation(minimumInterval: 1 / 30)) { context in
                let t = context.date.timeIntervalSinceReferenceDate
                bars((0..<Self.count).map { i in
                    let x = Double(i)
                    let wave = sin(t * 5.1 + x * 0.9) * 0.5 + sin(t * 3.3 - x * 1.7) * 0.3 + sin(t * 8.7 + x * 2.3) * 0.2
                    return 0.55 + 0.45 * wave
                })
            }
        }
    }

    private func bars(_ heights: [Double]) -> some View {
        HStack(alignment: .center, spacing: 2.5) {
            ForEach(0..<Self.count, id: \.self) { i in
                Capsule()
                    .fill(Color.primary.opacity(0.75))
                    .frame(width: 2.5, height: max(3, 16 * heights[i]))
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
